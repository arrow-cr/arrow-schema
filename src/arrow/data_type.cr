module Arrow
  # Precision unit for `Timestamp`, `Duration`, `Time32`, and `Time64` Arrow data types.
  enum TimeUnit : UInt8
    # Whole seconds (`"s"`).
    Second
    # Milliseconds, 10^-3 seconds (`"ms"`).
    Millisecond
    # Microseconds, 10^-6 seconds (`"us"`).
    Microsecond
    # Nanoseconds, 10^-9 seconds (`"ns"`).
    Nanosecond

    # Parses a short or full unit name (`"s"`, `"ms"`, `"us"`, `"ns"`, `"second"`, etc.),
    # returning `nil` for unknown values.
    def self.from_name?(raw : String?) : TimeUnit?
      return nil unless raw
      case raw.downcase
      when "s", "second", "seconds"            then Second
      when "ms", "millisecond", "milliseconds" then Millisecond
      when "us", "microsecond", "microseconds" then Microsecond
      when "ns", "nanosecond", "nanoseconds"   then Nanosecond
      else                                          nil
      end
    end

    # Returns the canonical short suffix (`"s"`, `"ms"`, `"us"`, or `"ns"`).
    def short_name : String
      case self
      in .second?      then "s"
      in .millisecond? then "ms"
      in .microsecond? then "us"
      in .nanosecond?  then "ns"
      end
    end
  end

  # Calendar/clock unit for Arrow `Interval` data types.
  enum IntervalUnit : UInt8
    # Signed 32-bit count of whole calendar months.
    YearMonth
    # Packed 64-bit `(days : Int32, milliseconds : Int32)` pair.
    DayTime
    # Packed 128-bit `(months : Int32, days : Int32, nanoseconds : Int64)` triple.
    MonthDayNano
  end

  # Physical layout of an Arrow `Union` data type.
  enum UnionMode : UInt8
    # Every child is as long as the union; row `i` lives at index `i` of its child.
    Sparse
    # Children hold only their own rows; an offsets buffer locates row `i` in its child.
    Dense
  end

  # Discriminant tag identifying the logical kind of an `Arrow::DataType`.
  enum TypeKind : UInt8
    Null
    Boolean
    Int8
    Int16
    Int32
    Int64
    UInt8
    UInt16
    UInt32
    UInt64
    Float32
    Float64
    Utf8View
    BinaryView
    Date32
    Timestamp
    Duration
    List
    Struct
    Dictionary
    Map
    Decimal128
    Interval
    Float16
    Date64
    Time32
    Time64
    Decimal32
    Decimal64
    Decimal256
    FixedSizeBinary
    FixedSizeList
    ListView
    Union
    RunEndEncoded

    # Returns `true` if this kind is `UInt8`.
    def uint8? : Bool
      u_int8?
    end

    # Returns `true` if this kind is `UInt16`.
    def uint16? : Bool
      u_int16?
    end

    # Returns `true` if this kind is `UInt32`.
    def uint32? : Bool
      u_int32?
    end

    # Returns `true` if this kind is `UInt64`.
    def uint64? : Bool
      u_int64?
    end
  end

  # Arrow-compatible logical data type descriptor.
  #
  # Compact 16-byte representation (`@packed : UInt64` + `@extra : Extra?`):
  # primitive, temporal (without timezone), decimal, and interval types require
  # zero heap allocations and compare in 2 CPU instructions.
  #
  # ```
  # int_t = Arrow::DataType::Int64
  # dec_t = Arrow::DataType::Decimal128.new(18, 4)
  # ts_t = Arrow::DataType::Timestamp.new(Arrow::TimeUnit::Microsecond, "UTC")
  # list_t = Arrow::DataType::List.new(Arrow::DataType::Utf8View)
  #
  # int_t.numeric?                                        # => true
  # dec_t.decimal_scale                                   # => 4
  # list_t.list_element_type == Arrow::DataType::Utf8View # => true
  # ```
  #
  # Nested types carry a complete `Field` per child (`#child_fields`: name, nullability,
  # metadata). The constructors taking plain `DataType`s make every child nullable, except
  # map keys and run ends, which Arrow requires to be non-nullable. Child names and nullability
  # take part in `#==`; child metadata does not, exactly like `Field#==`. Use
  # `#equals_with_metadata?` to compare everything and `#same_layout?` to compare structure only.
  struct DataType
    private FLAG_KEYS_SORTED   = 0x01_u8
    private FLAG_TIME_UNIT     = 0x02_u8
    private FLAG_PRECISION     = 0x04_u8
    private FLAG_SCALE         = 0x08_u8
    private FLAG_INTERVAL_UNIT = 0x10_u8
    # The upper half of `@packed` holds a byte width, list size, or union mode instead of
    # the scale and interval unit.
    private FLAG_FIXED_SIZE = 0x20_u8

    # :nodoc:
    class Extra
      getter timezone : String?
      getter child_types : Array(DataType)?
      getter child_names : Array(String)?
      # Always consistent with the types and names; `nil` when those do not describe fields.
      getter child_fields : Array(Field)?
      getter type_ids : Array(::Int8)?
      # Describes the values of a dictionary beyond their type; does not take part in `==`.
      getter value_field : Field?

      def initialize(
        @timezone : String? = nil,
        @child_types : Array(DataType)? = nil,
        @child_names : Array(String)? = nil,
        @child_fields : Array(Field)? = nil,
        @type_ids : Array(::Int8)? = nil,
        @value_field : Field? = nil,
      )
      end

      def ==(other : Extra) : Bool
        return true if same?(other)
        return false unless @timezone == other.timezone && @type_ids == other.type_ids
        if (mine = @child_fields) && (theirs = other.child_fields)
          mine == theirs
        else
          @child_types == other.child_types && @child_names == other.child_names
        end
      end

      def hash(hasher)
        hasher = @timezone.hash(hasher)
        hasher = @type_ids.hash(hasher)
        if fields = @child_fields
          fields.each { |field| hasher = field.hash(hasher) }
        else
          @child_types.try &.each { |child| hasher = child.hash(hasher) }
          @child_names.try &.each { |name| hasher = name.hash(hasher) }
        end
        hasher
      end
    end

    protected getter packed : ::UInt64
    protected getter extra : Extra?

    # Creates a new `DataType` with the specified `kind` and optional type parameters.
    # Prefer the constants (`Int64`, `Float64`, `Utf8View`, etc.) and parameterized builders
    # (`Timestamp.new`, `Decimal128.new`, `List.new`, etc.) for common types: they validate
    # their arguments, this one does not.
    #
    # Give children either as `child_fields` or as `child_types` with optional `child_names`.
    # `fixed_size` is the byte width of `FixedSizeBinary` or the list size of `FixedSizeList`.
    def initialize(
      kind : TypeKind,
      time_unit : TimeUnit? = nil,
      timezone : String? = nil,
      child_types : Array(DataType)? = nil,
      child_names : Array(String)? = nil,
      precision : ::UInt8? = nil,
      scale : ::Int8? = nil,
      keys_sorted : Bool = false,
      interval_unit : IntervalUnit? = nil,
      child_fields : Array(Field)? = nil,
      fixed_size : ::Int32? = nil,
      union_mode : UnionMode? = nil,
      type_ids : Array(::Int8)? = nil,
    )
      if kind.interval? && interval_unit.nil?
        interval_unit = IntervalUnit::MonthDayNano
      end

      flags = keys_sorted ? FLAG_KEYS_SORTED : 0_u8
      tu_raw = 0_u8
      if tu = time_unit
        flags |= FLAG_TIME_UNIT
        tu_raw = tu.value
      end
      prec_raw = 0_u8
      if p = precision
        flags |= FLAG_PRECISION
        prec_raw = p
      end
      scale_raw = 0_u8
      if s = scale
        flags |= FLAG_SCALE
        scale_raw = s.to_u8!
      end
      iu_raw = 0_u8
      if iu = interval_unit
        flags |= FLAG_INTERVAL_UNIT
        iu_raw = iu.value
      end

      @packed = kind.value.to_u64 |
                (flags.to_u64 << 8) |
                (tu_raw.to_u64 << 16) |
                (prec_raw.to_u64 << 24) |
                (scale_raw.to_u64 << 32) |
                (iu_raw.to_u64 << 40)

      if kind.union?
        union_mode ||= UnionMode::Sparse
        fixed_size = union_mode.value.to_i32
      end
      if size = fixed_size
        @packed |= FLAG_FIXED_SIZE.to_u64 << 8
        @packed = (@packed & 0xFFFF_FFFF_u64) | (size.to_u32!.to_u64 << 32)
      end

      if fields = child_fields
        fields = fields.dup
        # Arrow requires both to be non-nullable, so a nullable one is the same type.
        if (kind.map? || kind.run_end_encoded?) && fields.size > 0 && fields[0].nullable?
          fields[0] = fields[0].with_nullable(false)
        end
        child_types = fields.map(&.data_type)
        child_names = fields.map(&.name)
      elsif types = child_types
        fields = DataType.default_child_fields(kind, types, child_names)
      end
      if kind.union? && type_ids.nil? && (types = child_types)
        type_ids = Array(::Int8).new(types.size, &.to_i8)
      end

      @extra = if timezone.nil? && child_types.nil? && child_names.nil?
                 nil
               else
                 Extra.new(timezone, child_types, child_names, fields, type_ids)
               end
    end

    # Fields described by bare child types and names, or `nil` if they describe none
    # (dictionaries, whose children are not fields, and structs without matching names).
    protected def self.default_child_fields(kind : TypeKind, types : Array(DataType), names : Array(String)?) : Array(Field)?
      defaults = case kind
                 when .list?, .list_view?, .fixed_size_list? then {"item"}
                 when .map?                                  then {"key", "value"}
                 when .run_end_encoded?                      then {"run_ends", "values"}
                 when .struct?, .union?                      then Tuple.new
                 else                                             return nil
                 end
      Array(Field).new(types.size) do |i|
        name = names.try(&.[i]?) || defaults[i]? || return nil
        Field.new(name, types[i], nullable: !(i == 0 && (kind.map? || kind.run_end_encoded?)))
      end
    end

    protected def initialize(*, @packed : ::UInt64, @extra : Extra? = nil)
    end

    # The `Null` logical data type (all values are null).
    Null = new(packed: TypeKind::Null.value.to_u64)

    # The bit-packed `Boolean` logical data type.
    Boolean = new(packed: TypeKind::Boolean.value.to_u64)

    # The signed 8-bit integer (`Int8`) data type.
    Int8 = new(packed: TypeKind::Int8.value.to_u64)

    # The signed 16-bit integer (`Int16`) data type.
    Int16 = new(packed: TypeKind::Int16.value.to_u64)

    # The signed 32-bit integer (`Int32`) data type.
    Int32 = new(packed: TypeKind::Int32.value.to_u64)

    # The signed 64-bit integer (`Int64`) data type.
    Int64 = new(packed: TypeKind::Int64.value.to_u64)

    # The unsigned 8-bit integer (`UInt8`) data type.
    UInt8 = new(packed: TypeKind::UInt8.value.to_u64)

    # The unsigned 16-bit integer (`UInt16`) data type.
    UInt16 = new(packed: TypeKind::UInt16.value.to_u64)

    # The unsigned 32-bit integer (`UInt32`) data type.
    UInt32 = new(packed: TypeKind::UInt32.value.to_u64)

    # The unsigned 64-bit integer (`UInt64`) data type.
    UInt64 = new(packed: TypeKind::UInt64.value.to_u64)

    # The 16-bit IEEE 754 floating-point (`Float16`) data type.
    Float16 = new(packed: TypeKind::Float16.value.to_u64)

    # The 32-bit IEEE 754 floating-point (`Float32`) data type.
    Float32 = new(packed: TypeKind::Float32.value.to_u64)

    # The 64-bit IEEE 754 floating-point (`Float64`) data type.
    Float64 = new(packed: TypeKind::Float64.value.to_u64)

    # Alias for `Utf8View` (Arrow German-style UTF-8 string view).
    Utf8 = new(packed: TypeKind::Utf8View.value.to_u64)

    # The Arrow `Utf8View` (German-style string view) data type.
    Utf8View = new(packed: TypeKind::Utf8View.value.to_u64)

    # The Arrow `BinaryView` (German-style binary view) data type.
    BinaryView = new(packed: TypeKind::BinaryView.value.to_u64)

    # The `Date32` data type (32-bit signed days since Unix epoch).
    Date32 = new(packed: TypeKind::Date32.value.to_u64)

    # The `Date64` data type (64-bit signed milliseconds since Unix epoch, whole days).
    Date64 = new(packed: TypeKind::Date64.value.to_u64)

    # Builder for `Time32` data types: 32-bit time of day in seconds or milliseconds.
    module Time32
      # Returns a `Time32` data type with the given `unit` (`Second` or `Millisecond`).
      def self.new(unit : TimeUnit = TimeUnit::Millisecond) : DataType
        DataType.time32(unit)
      end
    end

    # Builder for `Time64` data types: 64-bit time of day in microseconds or nanoseconds.
    module Time64
      # Returns a `Time64` data type with the given `unit` (`Microsecond` or `Nanosecond`).
      def self.new(unit : TimeUnit = TimeUnit::Nanosecond) : DataType
        DataType.time64(unit)
      end
    end

    # Builder for time-of-day data types (`Time32` for seconds/milliseconds, `Time64` for microseconds/nanoseconds).
    module Time
      # Returns a time-of-day data type for `unit`.
      def self.new(unit : TimeUnit) : DataType
        DataType.time(unit)
      end
    end

    # Builder for `Timestamp` data types.
    module Timestamp
      # Returns a `Timestamp` data type with the given `unit` and optional IANA `timezone`.
      def self.new(unit : TimeUnit = TimeUnit::Nanosecond, timezone : String? = nil) : DataType
        DataType.timestamp(unit, timezone)
      end
    end

    # Builder for `Duration` data types.
    module Duration
      # Returns a `Duration` data type measuring elapsed time in `unit`.
      def self.new(unit : TimeUnit = TimeUnit::Nanosecond) : DataType
        DataType.duration(unit)
      end
    end

    # Builder for calendar/clock `Interval` data types.
    module Interval
      # Returns an `Interval` data type with the given `unit`.
      def self.new(unit : IntervalUnit = IntervalUnit::MonthDayNano) : DataType
        DataType.interval(unit)
      end
    end

    # Builder for `List` data types.
    module List
      # Returns a `List` data type whose elements have `element_type` and child field `element_name`.
      def self.new(element_type : DataType, element_name : String = "item") : DataType
        DataType.list(element_type, element_name)
      end

      # Returns a `List` data type with the given `element` field.
      def self.new(element : Field) : DataType
        DataType.list(element)
      end
    end

    # Builder for `ListView` data types.
    module ListView
      # Returns a `ListView` data type whose elements have `element_type` and child field `element_name`.
      def self.new(element_type : DataType, element_name : String = "item") : DataType
        DataType.list_view(element_type, element_name)
      end

      # Returns a `ListView` data type with the given `element` field.
      def self.new(element : Field) : DataType
        DataType.list_view(element)
      end
    end

    # Builder for `FixedSizeList` data types.
    module FixedSizeList
      # Returns a `FixedSizeList` data type whose rows all have `size` elements.
      def self.new(element_type : DataType, size : ::Int32, element_name : String = "item") : DataType
        DataType.fixed_size_list(element_type, size, element_name)
      end

      # Returns a `FixedSizeList` data type with the given `element` field and `size`.
      def self.new(element : Field, size : ::Int32) : DataType
        DataType.fixed_size_list(element, size)
      end
    end

    # Builder for `FixedSizeBinary` data types.
    module FixedSizeBinary
      # Returns a `FixedSizeBinary` data type whose values all have `byte_width` bytes.
      def self.new(byte_width : ::Int32) : DataType
        DataType.fixed_size_binary(byte_width)
      end
    end

    # Builder for `Struct` data types.
    module Struct
      # Returns a `Struct` data type from ordered `{name, data_type}` field pairs.
      def self.new(fields : Array({String, DataType})) : DataType
        DataType.struct_type(fields)
      end

      # Returns a `Struct` data type from complete child `fields`.
      def self.new(fields : Array(Field)) : DataType
        DataType.struct_type(fields)
      end
    end

    # Builder for `Union` data types.
    module Union
      # Returns a `Union` data type of `fields` with the given `mode` and optional `type_ids`.
      def self.new(
        fields : Array(Field),
        mode : UnionMode = UnionMode::Sparse,
        type_ids : Array(::Int8)? = nil,
      ) : DataType
        DataType.union(fields, mode, type_ids)
      end
    end

    # Builder for `RunEndEncoded` data types.
    module RunEndEncoded
      # Returns a `RunEndEncoded` data type for `value_type` and `run_end_type`.
      def self.new(value_type : DataType, run_end_type : DataType = DataType::Int32) : DataType
        DataType.run_end_encoded(value_type, run_end_type)
      end

      # Returns a `RunEndEncoded` data type with the given `values` field and `run_end_type`.
      def self.new(values : Field, run_end_type : DataType = DataType::Int32) : DataType
        DataType.run_end_encoded(values, run_end_type)
      end
    end

    # Builder for `Dictionary` data types.
    module Dictionary
      # Returns a `Dictionary` data type pairing an integer `index_type` with a `value_type`.
      def self.new(
        index_type : DataType = DataType::Int32,
        value_type : DataType = DataType::Utf8View,
      ) : DataType
        DataType.dictionary(index_type, value_type)
      end

      # Returns a `Dictionary` data type whose values are described by a complete `value` field.
      def self.new(index_type : DataType, value : Field) : DataType
        DataType.dictionary(index_type, value)
      end
    end

    # Builder for `Map` data types.
    module Map
      # Returns a `Map` data type mapping `key_type` entries to `value_type` entries.
      def self.new(
        key_type : DataType,
        value_type : DataType,
        key_name : String = "key",
        value_name : String = "value",
        keys_sorted : Bool = false,
      ) : DataType
        DataType.map(key_type, value_type, key_name, value_name, keys_sorted)
      end

      # Returns a `Map` data type from complete `key` and `value` fields.
      def self.new(key : Field, value : Field, keys_sorted : Bool = false) : DataType
        DataType.map(key, value, keys_sorted)
      end
    end

    {% for spec in [{32, 9}, {64, 18}, {128, 38}, {256, 76}] %}
      # Builder for fixed-precision `Decimal{{spec[0]}}` data types.
      module Decimal{{spec[0]}}
        # Returns a `Decimal{{spec[0]}}(precision, scale)` data type with `precision` in `1..{{spec[1]}}`.
        def self.new(precision : Int = {{spec[1]}}, scale : Int = 0) : DataType
          DataType.decimal{{spec[0]}}(precision, scale)
        end
      end
    {% end %}

    # Builder for decimal data types (`Decimal128` for `precision <= 38`, `Decimal256` above).
    module Decimal
      # Returns the narrowest of `Decimal128` and `Decimal256` holding `precision` digits.
      def self.new(precision : Int, scale : Int = 0) : DataType
        DataType.decimal(precision, scale)
      end
    end

    # Returns the logical `TypeKind` discriminant of this data type.
    @[AlwaysInline]
    def kind : TypeKind
      TypeKind.from_value((@packed & 0xFF_u64).to_u8)
    end

    # Returns the `TimeUnit` for `Timestamp` and `Duration` types, or `nil` otherwise.
    @[AlwaysInline]
    def time_unit : TimeUnit?
      (((@packed >> 8) & FLAG_TIME_UNIT.to_u64) != 0_u64) ? TimeUnit.from_value(((@packed >> 16) & 0xFF_u64).to_u8) : nil
    end

    # Returns the optional IANA timezone string for `Timestamp` types, or `nil`.
    @[AlwaysInline]
    def timezone : String?
      @extra.try(&.timezone)
    end

    # Returns the child `DataType` array for nested types, or `nil`. A `Dictionary` has two
    # children: its index type and its value type.
    @[AlwaysInline]
    def child_types : Array(DataType)?
      @extra.try(&.child_types)
    end

    # Returns the child field names of a nested type, or `nil`. See `#child_fields`.
    @[AlwaysInline]
    def child_names : Array(String)?
      @extra.try(&.child_names)
    end

    # Returns the child fields, with nullability and metadata, of `List`, `ListView`,
    # `FixedSizeList` (element), `Struct`, `Union` (members), `Map` (key, value), and
    # `RunEndEncoded` (run ends, values) types. `nil` for every other type, `Dictionary` included
    # (see `#dict_value_field`).
    # Do not modify the returned array.
    @[AlwaysInline]
    def child_fields : Array(Field)?
      @extra.try(&.child_fields)
    end

    # Returns the child field at `index`, raising `TypeError` if this type has none there.
    def child_field(index : ::Int32 = 0) : Field
      child_fields.try(&.[index]?) || raise TypeError.new("DataType #{self} has no child field #{index}")
    end

    # Returns the byte width of a `FixedSizeBinary` or the list size of a `FixedSizeList`, or `nil`.
    def fixed_size : ::Int32?
      k = kind
      (k.fixed_size_binary? || k.fixed_size_list?) ? (@packed >> 32).to_u32!.to_i32! : nil
    end

    # Returns the byte width of a `FixedSizeBinary` type, raising `TypeError` otherwise.
    def fixed_byte_width : ::Int32
      size = fixed_size
      raise TypeError.new("DataType #{self} is not a FixedSizeBinary") unless size && fixed_size_binary?
      size
    end

    # Returns the list size of a `FixedSizeList` type, raising `TypeError` otherwise.
    def fixed_list_size : ::Int32
      size = fixed_size
      raise TypeError.new("DataType #{self} is not a FixedSizeList") unless size && fixed_size_list?
      size
    end

    # Returns the `UnionMode` of a `Union` type, or `nil`.
    def union_mode : UnionMode?
      kind.union? ? UnionMode.from_value((@packed >> 32).to_u8!) : nil
    end

    # Returns the type id of each `Union` member, in `#child_fields` order, or `nil`.
    # Do not modify the returned array.
    def union_type_ids : Array(::Int8)?
      @extra.try(&.type_ids)
    end

    # Returns the precision of decimal types, or `nil` otherwise.
    @[AlwaysInline]
    def precision : ::UInt8?
      (((@packed >> 8) & FLAG_PRECISION.to_u64) != 0_u64) ? ((@packed >> 24) & 0xFF_u64).to_u8 : nil
    end

    # Returns the scale of decimal types, or `nil` otherwise. It may be negative or exceed the precision.
    @[AlwaysInline]
    def scale : ::Int8?
      (((@packed >> 8) & FLAG_SCALE.to_u64) != 0_u64) ? ((@packed >> 32) & 0xFF_u64).to_u8.to_i8! : nil
    end

    # Returns `true` if a `Map` type declares its keys to be sorted.
    @[AlwaysInline]
    def keys_sorted? : Bool
      ((@packed >> 8) & FLAG_KEYS_SORTED.to_u64) != 0_u64
    end

    # Returns the `IntervalUnit` for `Interval` types, or `nil` otherwise.
    @[AlwaysInline]
    def interval_unit : IntervalUnit?
      (((@packed >> 8) & FLAG_INTERVAL_UNIT.to_u64) != 0_u64) ? IntervalUnit.from_value(((@packed >> 40) & 0xFF_u64).to_u8) : nil
    end

    # Returns the `Null` logical data type (all values are null).
    @[AlwaysInline]
    def self.null : DataType
      Null
    end

    # Returns the bit-packed `Boolean` logical data type.
    @[AlwaysInline]
    def self.boolean : DataType
      Boolean
    end

    # Returns the signed 8-bit integer (`Int8`) data type.
    @[AlwaysInline]
    def self.int8 : DataType
      Int8
    end

    # Returns the signed 16-bit integer (`Int16`) data type.
    @[AlwaysInline]
    def self.int16 : DataType
      Int16
    end

    # Returns the signed 32-bit integer (`Int32`) data type.
    @[AlwaysInline]
    def self.int32 : DataType
      Int32
    end

    # Returns the signed 64-bit integer (`Int64`) data type.
    @[AlwaysInline]
    def self.int64 : DataType
      Int64
    end

    # Returns the unsigned 8-bit integer (`UInt8`) data type.
    @[AlwaysInline]
    def self.uint8 : DataType
      UInt8
    end

    # Returns the unsigned 16-bit integer (`UInt16`) data type.
    @[AlwaysInline]
    def self.uint16 : DataType
      UInt16
    end

    # Returns the unsigned 32-bit integer (`UInt32`) data type.
    @[AlwaysInline]
    def self.uint32 : DataType
      UInt32
    end

    # Returns the unsigned 64-bit integer (`UInt64`) data type.
    @[AlwaysInline]
    def self.uint64 : DataType
      UInt64
    end

    # Returns the 32-bit IEEE 754 floating-point (`Float32`) data type.
    @[AlwaysInline]
    def self.float32 : DataType
      Float32
    end

    # Returns the 64-bit IEEE 754 floating-point (`Float64`) data type.
    @[AlwaysInline]
    def self.float64 : DataType
      Float64
    end

    # Returns the 16-bit IEEE 754 floating-point (`Float16`) data type.
    def self.float16 : DataType
      Float16
    end

    # Alias for `.utf8_view` (Arrow German-style UTF-8 string view).
    @[AlwaysInline]
    def self.utf8 : DataType
      Utf8
    end

    # Returns the Arrow `Utf8View` (German-style string view) data type.
    @[AlwaysInline]
    def self.utf8_view : DataType
      Utf8View
    end

    # Returns the Arrow `BinaryView` (German-style binary view) data type.
    @[AlwaysInline]
    def self.binary_view : DataType
      BinaryView
    end

    # Returns the `Date32` data type (32-bit signed days since Unix epoch).
    @[AlwaysInline]
    def self.date32 : DataType
      Date32
    end

    # Returns the `Date64` data type (64-bit signed milliseconds since Unix epoch, whole days).
    def self.date64 : DataType
      Date64
    end

    # Returns a `Time32` data type: 32-bit time of day in seconds or milliseconds.
    def self.time32(unit : TimeUnit = TimeUnit::Millisecond) : DataType
      unless unit.second? || unit.millisecond?
        raise ArgumentError.new("Time32 unit must be Second or Millisecond, got #{unit}")
      end
      new(TypeKind::Time32, time_unit: unit)
    end

    # Returns a `Time64` data type: 64-bit time of day in microseconds or nanoseconds.
    def self.time64(unit : TimeUnit = TimeUnit::Nanosecond) : DataType
      unless unit.microsecond? || unit.nanosecond?
        raise ArgumentError.new("Time64 unit must be Microsecond or Nanosecond, got #{unit}")
      end
      new(TypeKind::Time64, time_unit: unit)
    end

    # Returns a time-of-day data type for any `unit`: `Time32` for seconds and milliseconds,
    # `Time64` for microseconds and nanoseconds.
    def self.time(unit : TimeUnit) : DataType
      unit <= TimeUnit::Millisecond ? time32(unit) : time64(unit)
    end

    # Returns a `Timestamp` data type with the given `unit` and optional IANA `timezone`.
    def self.timestamp(unit : TimeUnit = TimeUnit::Nanosecond, timezone : String? = nil) : DataType
      new(TypeKind::Timestamp, time_unit: unit, timezone: timezone)
    end

    # Returns a `Duration` data type measuring elapsed time in `unit`.
    def self.duration(unit : TimeUnit = TimeUnit::Nanosecond) : DataType
      new(TypeKind::Duration, time_unit: unit)
    end

    # Returns a calendar/clock `Interval` data type with the given `unit`.
    def self.interval(unit : IntervalUnit = IntervalUnit::MonthDayNano) : DataType
      new(TypeKind::Interval, interval_unit: unit)
    end

    # Returns a `List` data type whose elements have `element_type` and child field `element_name`.
    def self.list(element_type : DataType, element_name : String = "item") : DataType
      new(TypeKind::List, child_types: [element_type], child_names: [element_name])
    end

    # Returns a `List` data type with the given `element` field.
    def self.list(element : Field) : DataType
      new(TypeKind::List, child_fields: [element])
    end

    # Returns a `ListView` data type: like `List`, but rows may overlap and come in any order.
    def self.list_view(element_type : DataType, element_name : String = "item") : DataType
      new(TypeKind::ListView, child_types: [element_type], child_names: [element_name])
    end

    # Returns a `ListView` data type with the given `element` field.
    def self.list_view(element : Field) : DataType
      new(TypeKind::ListView, child_fields: [element])
    end

    # Returns a `FixedSizeList` data type whose rows all have `size` elements.
    def self.fixed_size_list(element_type : DataType, size : ::Int32, element_name : String = "item") : DataType
      fixed_size_list(Field.new(element_name, element_type), size)
    end

    # Returns a `FixedSizeList` data type with the given `element` field.
    def self.fixed_size_list(element : Field, size : ::Int32) : DataType
      raise ArgumentError.new("Negative FixedSizeList size: #{size}") if size < 0
      new(TypeKind::FixedSizeList, child_fields: [element], fixed_size: size)
    end

    # Returns a `FixedSizeBinary` data type whose values all have `byte_width` bytes.
    def self.fixed_size_binary(byte_width : ::Int32) : DataType
      raise ArgumentError.new("Negative FixedSizeBinary width: #{byte_width}") if byte_width < 0
      new(TypeKind::FixedSizeBinary, fixed_size: byte_width)
    end

    # Returns a `Struct` data type from ordered `{name, data_type}` field pairs.
    def self.struct_type(fields : Array({String, DataType})) : DataType
      names = Array(String).new(fields.size) { |i| fields[i][0] }
      types = Array(DataType).new(fields.size) { |i| fields[i][1] }
      new(TypeKind::Struct, child_types: types, child_names: names)
    end

    # Returns a `Struct` data type from complete child `fields`.
    def self.struct_type(fields : Array(Field)) : DataType
      new(TypeKind::Struct, child_fields: fields)
    end

    # Returns a `Union` data type of `fields`. `type_ids` gives the id (`0..127`) that marks
    # rows of each field, by default its position.
    def self.union(
      fields : Array(Field),
      mode : UnionMode = UnionMode::Sparse,
      type_ids : Array(::Int8)? = nil,
    ) : DataType
      raise ArgumentError.new("Union has #{fields.size} fields, at most 128 are possible") if fields.size > 128
      if ids = type_ids
        unless ids.size == fields.size
          raise ArgumentError.new("Union has #{fields.size} fields but #{ids.size} type ids")
        end
        raise ArgumentError.new("Union type ids must be in 0..127, got #{ids}") if ids.any?(&.<(0))
        raise ArgumentError.new("Union type ids must be unique, got #{ids}") if ids.uniq.size != ids.size
      end
      new(TypeKind::Union, child_fields: fields, union_mode: mode, type_ids: type_ids.dup)
    end

    # Returns a `RunEndEncoded` data type: `value_type` values repeated up to the logical
    # row index stored in `run_end_type` (`Int16`, `Int32`, or `Int64`).
    def self.run_end_encoded(value_type : DataType, run_end_type : DataType = DataType.int32) : DataType
      run_end_encoded(Field.new("values", value_type), run_end_type)
    end

    # Returns a `RunEndEncoded` data type with the given `values` field.
    def self.run_end_encoded(values : Field, run_end_type : DataType = DataType.int32) : DataType
      unless run_end_type.kind.int16? || run_end_type.kind.int32? || run_end_type.kind.int64?
        raise ArgumentError.new("Run end type must be Int16, Int32, or Int64, got #{run_end_type}")
      end
      new(TypeKind::RunEndEncoded, child_fields: [Field.new("run_ends", run_end_type, nullable: false), values])
    end

    # Returns a `Dictionary` data type pairing an integer `index_type` with a `value_type`.
    def self.dictionary(
      index_type : DataType = DataType.int32,
      value_type : DataType = DataType.utf8_view,
    ) : DataType
      unless index_type.integer?
        raise ArgumentError.new("Dictionary index type must be an integer type, got #{index_type}")
      end
      new(TypeKind::Dictionary, child_types: [index_type, value_type])
    end

    # Returns a `Dictionary` data type whose values are described by a complete field. Its
    # metadata, for example the name of an extension type, is kept in `#dict_value_field`. Like
    # all child metadata it does not take part in `#==`, and neither do the name and nullability.
    def self.dictionary(index_type : DataType, value : Field) : DataType
      plain = dictionary(index_type, value.data_type)
      new(
        packed: plain.packed,
        extra: Extra.new(child_types: plain.child_types, value_field: value),
      )
    end

    # Returns a `Map` data type mapping `key_type` entries to `value_type` entries.
    def self.map(
      key_type : DataType,
      value_type : DataType,
      key_name : String = "key",
      value_name : String = "value",
      keys_sorted : Bool = false,
    ) : DataType
      new(
        TypeKind::Map,
        child_types: [key_type, value_type],
        child_names: [key_name, value_name],
        keys_sorted: keys_sorted,
      )
    end

    # Returns a `Map` data type from complete `key` and `value` fields.
    # The key is stored as non-nullable, as Arrow requires.
    def self.map(key : Field, value : Field, keys_sorted : Bool = false) : DataType
      new(TypeKind::Map, child_fields: [key, value], keys_sorted: keys_sorted)
    end

    {% for spec in [{32, 9}, {64, 18}, {128, 38}, {256, 76}] %}
      # Returns a fixed-precision `Decimal{{spec[0]}}(precision, scale)` data type with
      # `precision` in `1..{{spec[1]}}`. As in Arrow, `scale` may be negative (trailing zeros) or
      # exceed the precision (leading fractional zeros); this library stores it as `Int8`.
      def self.decimal{{spec[0]}}(precision : Int = {{spec[1]}}, scale : Int = 0) : DataType
        unless precision >= 1 && precision <= {{spec[1]}}
          raise ArgumentError.new("Decimal{{spec[0]}} precision must be in 1..{{spec[1]}}, got #{precision}")
        end
        unless scale >= ::Int8::MIN && scale <= ::Int8::MAX
          raise ArgumentError.new("Decimal{{spec[0]}} scale must be in -128..127, got #{scale}")
        end
        new(TypeKind::Decimal{{spec[0]}}, precision: precision.to_u8, scale: scale.to_i8)
      end
    {% end %}

    # Returns the narrowest of `Decimal128` and `Decimal256` holding `precision` digits.
    # (`Decimal32` and `Decimal64` are recent additions to Arrow that many readers lack.)
    def self.decimal(precision : Int, scale : Int = 0) : DataType
      precision <= 38 ? decimal128(precision, scale) : decimal256(precision, scale)
    end

    # Returns `true` for signed integer types (`Int8`, `Int16`, `Int32`, `Int64`).
    def signed_int? : Bool
      k = kind
      k.int8? || k.int16? || k.int32? || k.int64?
    end

    # Returns `true` for unsigned integer types (`UInt8`, `UInt16`, `UInt32`, `UInt64`).
    def unsigned_int? : Bool
      k = kind
      k.uint8? || k.uint16? || k.uint32? || k.uint64?
    end

    # Returns `true` for any signed or unsigned integer type.
    def integer? : Bool
      signed_int? || unsigned_int?
    end

    # Returns `true` for floating-point types (`Float16`, `Float32`, `Float64`).
    def float? : Bool
      k = kind
      k.float32? || k.float64? || k.float16?
    end

    # Returns `true` if this type is `Decimal128`.
    def decimal128? : Bool
      kind.decimal128?
    end

    # Returns `true` if this is a `Decimal32` type.
    def decimal32? : Bool
      kind.decimal32?
    end

    # Returns `true` if this is a `Decimal64` type.
    def decimal64? : Bool
      kind.decimal64?
    end

    # Returns `true` if this is a `Decimal256` type.
    def decimal256? : Bool
      kind.decimal256?
    end

    # Returns `true` for decimal types of any width. Only `#decimal128?` ones are backed by
    # `Decimal128Array`.
    def decimal? : Bool
      k = kind
      k.decimal128? || k.decimal32? || k.decimal64? || k.decimal256?
    end

    # Returns `true` for numeric types (integers, floats, and decimals).
    def numeric? : Bool
      integer? || float? || decimal?
    end

    # Returns `true` if this type is `Null`.
    def null? : Bool
      kind.null?
    end

    # Returns `true` if this type is `Boolean`.
    def boolean? : Bool
      kind.boolean?
    end

    # Returns `true` if this type is `Utf8View`.
    def string? : Bool
      kind.utf8_view?
    end

    # Returns `true` if this type is `BinaryView`.
    def binary? : Bool
      kind.binary_view?
    end

    # Returns `true` if this type is `Interval`.
    def interval? : Bool
      kind.interval?
    end

    # Returns `true` for temporal types (dates, times, `Timestamp`, `Duration`, `Interval`).
    def temporal? : Bool
      k = kind
      date? || time? || k.timestamp? || k.duration? || k.interval?
    end

    # Returns `true` for `Date32` and `Date64`.
    def date? : Bool
      k = kind
      k.date32? || k.date64?
    end

    # Returns `true` for `Time32` and `Time64`.
    def time? : Bool
      k = kind
      k.time32? || k.time64?
    end

    # Returns `true` if this type is `FixedSizeBinary`.
    def fixed_size_binary? : Bool
      kind.fixed_size_binary?
    end

    # Returns `true` if this type is `FixedSizeList`.
    def fixed_size_list? : Bool
      kind.fixed_size_list?
    end

    # Returns `true` if this type is `ListView`.
    def list_view? : Bool
      kind.list_view?
    end

    # Returns `true` for `List`, `ListView`, and `FixedSizeList`.
    def list_like? : Bool
      list? || list_view? || fixed_size_list?
    end

    # Returns `true` if this type is `Union`.
    def union? : Bool
      kind.union?
    end

    # Returns `true` if this type is `RunEndEncoded`.
    def run_end_encoded? : Bool
      kind.run_end_encoded?
    end

    # Returns `true` if this type is `List` (see `#list_like?` for its variants).
    def list? : Bool
      kind.list?
    end

    # Returns `true` if this type is `Struct`.
    def struct? : Bool
      kind.struct?
    end

    # Returns `true` if this type is `Dictionary`.
    def dictionary? : Bool
      kind.dictionary?
    end

    # Returns `true` if this type is `Map`.
    def map? : Bool
      kind.map?
    end

    # Returns `true` for types with child types (lists, `Struct`, `Map`, `Union`, `Dictionary`,
    # `RunEndEncoded`).
    def nested? : Bool
      list_like? || struct? || dictionary? || map? || union? || run_end_encoded?
    end

    # Returns the element `DataType` of a list-like type, raising `TypeError` otherwise.
    def list_element_type : DataType
      unless list_like? && (ct = child_types) && !ct.empty?
        raise TypeError.new("DataType #{self} is not a List")
      end
      ct[0]
    end

    # Returns the child element field name of a list-like type (defaults to `"item"`).
    def list_element_name : String
      unless list_like?
        raise TypeError.new("DataType #{self} is not a List")
      end
      child_names.try(&.first?) || "item"
    end

    # Returns the `{name, DataType}` field pairs of a `Struct` type, raising `TypeError` otherwise.
    def struct_fields : Array({String, DataType})
      unless struct? && (ct = child_types) && (cn = child_names)
        raise TypeError.new("DataType #{self} is not a Struct")
      end
      Array({String, DataType}).new(ct.size) { |i| {cn[i], ct[i]} }
    end

    # Returns the integer key/index `DataType` of a `Dictionary` type, raising `TypeError` otherwise.
    def dict_index_type : DataType
      unless dictionary? && (ct = child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Dictionary")
      end
      ct[0]
    end

    # Returns the value `DataType` of a `Dictionary` type, raising `TypeError` otherwise.
    def dict_value_type : DataType
      unless dictionary? && (ct = child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Dictionary")
      end
      ct[1]
    end

    # Returns the field describing the values of a `Dictionary` type, raising `TypeError`
    # otherwise. Without one given at construction it is nullable, has no metadata, and is
    # called `"dictionary"`.
    def dict_value_field : Field
      value_type = dict_value_type
      @extra.try(&.value_field) || Field.new("dictionary", value_type)
    end

    # Returns the key `DataType` of a `Map` type, raising `TypeError` otherwise.
    def map_key_type : DataType
      unless map? && (ct = child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Map")
      end
      ct[0]
    end

    # Returns the value `DataType` of a `Map` type, raising `TypeError` otherwise.
    def map_value_type : DataType
      unless map? && (ct = child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Map")
      end
      ct[1]
    end

    # Returns the key field name of a `Map` type (defaults to `"key"`).
    def map_key_name : String
      unless map?
        raise TypeError.new("DataType #{self} is not a Map")
      end
      child_names.try(&.[0]?) || "key"
    end

    # Returns the value field name of a `Map` type (defaults to `"value"`).
    def map_value_name : String
      unless map?
        raise TypeError.new("DataType #{self} is not a Map")
      end
      child_names.try(&.[1]?) || "value"
    end

    # Returns `\{\{key_name, key_type}, \{value_name, value_type}}` for a `Map` type.
    def map_fields : Tuple(Tuple(String, DataType), Tuple(String, DataType))
      { {map_key_name, map_key_type}, {map_value_name, map_value_type} }
    end

    # Returns the run end `DataType` of a `RunEndEncoded` type, raising `TypeError` otherwise.
    def run_end_type : DataType
      raise TypeError.new("DataType #{self} is not RunEndEncoded") unless run_end_encoded?
      child_field(0).data_type
    end

    # Returns the value `DataType` of a `RunEndEncoded` type, raising `TypeError` otherwise.
    def run_value_type : DataType
      raise TypeError.new("DataType #{self} is not RunEndEncoded") unless run_end_encoded?
      child_field(1).data_type
    end

    # Returns the precision of a decimal type, raising `TypeError` otherwise.
    def decimal_precision : ::UInt8
      unless decimal? && (p = precision)
        raise TypeError.new("DataType #{self} is not a decimal")
      end
      p
    end

    # Returns the scale of a decimal type, raising `TypeError` otherwise.
    def decimal_scale : ::Int8
      unless decimal? && (s = scale)
        raise TypeError.new("DataType #{self} is not a decimal")
      end
      s
    end

    # Returns the fixed byte width for primitive/temporal/decimal/interval types,
    # or `nil` for variable-width or nested types, and for `FixedSizeBinary` (see `#fixed_size`).
    def primitive_byte_width : ::Int32?
      case kind
      when .int8?, .uint8?                                                                        then 1
      when .int16?, .uint16?, .float16?                                                           then 2
      when .int32?, .uint32?, .float32?, .date32?, .time32?, .decimal32?                          then 4
      when .int64?, .uint64?, .float64?, .timestamp?, .duration?, .date64?, .time64?, .decimal64? then 8
      when .decimal128?                                                                           then 16
      when .decimal256?                                                                           then 32
      when .interval?
        case (interval_unit || IntervalUnit::MonthDayNano)
        when .year_month?     then 4
        when .day_time?       then 8
        when .month_day_nano? then 16
        end
      else
        nil
      end
    end

    # Returns `true` if `self` and `other` have identical `kind` and type parameters.
    @[AlwaysInline]
    def ==(other : DataType) : Bool
      return false unless @packed == other.packed
      e1 = @extra
      e2 = other.extra
      return true if e1.same?(e2)
      return false if e1.nil? || e2.nil?
      e1 == e2
    end

    # Returns `true` if the types are equal and so is the metadata of all child fields.
    def equals_with_metadata?(other : DataType) : Bool
      return false unless self == other
      mine = child_fields
      theirs = other.child_fields
      if mine && theirs
        mine.zip(theirs) { |a, b| return false unless a.equals_with_metadata?(b) }
      elsif (types = child_types) && (other_types = other.child_types)
        types.zip(other_types) { |a, b| return false unless a.equals_with_metadata?(b) }
        return false if dictionary? && !Field.same_metadata?(dict_value_field.metadata, other.dict_value_field.metadata)
      end
      true
    end

    # Returns `true` if the types differ at most in the names, nullability, and metadata of
    # nested fields, so that arrays of one can be relabelled as the other.
    def same_layout?(other : DataType) : Bool
      return false unless @packed == other.packed && timezone == other.timezone
      return false unless union_type_ids == other.union_type_ids
      mine = child_types
      theirs = other.child_types
      return mine == theirs unless mine && theirs
      mine.size == theirs.size && mine.each_with_index.all? { |type, i| type.same_layout?(theirs[i]) }
    end

    def hash(hasher)
      hasher = @packed.hash(hasher)
      if e = @extra
        hasher = e.hash(hasher)
      end
      hasher
    end

    def to_s(io : IO) : Nil
      case kind
      when .timestamp?
        io << "Timestamp(" << time_unit
        if tz = timezone
          io << ", " << tz.inspect
        end
        io << ')'
      when .duration?
        io << "Duration(" << time_unit << ')'
      when .time32?, .time64?
        io << kind << '(' << time_unit << ')'
      when .fixed_size_binary?
        io << "FixedSizeBinary(" << fixed_size << ')'
      when .list?, .list_view?
        io << kind << '<'
        child_fields.try(&.first?).try { |field| child_to_s(io, field, "item") }
        io << '>'
      when .fixed_size_list?
        io << "FixedSizeList<"
        child_fields.try(&.first?).try { |field| child_to_s(io, field, "item") }
        io << ", " << fixed_size << '>'
      when .struct?
        io << "Struct<"
        child_fields.try &.each_with_index do |field, i|
          io << ", " if i > 0
          child_to_s(io, field)
        end
        io << '>'
      when .union?
        io << union_mode << "Union<"
        ids = union_type_ids
        child_fields.try &.each_with_index do |field, i|
          io << ", " if i > 0
          io << ids[i] << '=' if ids
          child_to_s(io, field)
        end
        io << '>'
      when .run_end_encoded?
        io << "RunEndEncoded<"
        if fields = child_fields
          io << fields[0].data_type << ", "
          child_to_s(io, fields[1], "values")
        end
        io << '>'
      when .dictionary?
        io << "Dictionary<"
        if (ct = child_types) && ct.size >= 2
          ct[0].to_s(io)
          io << ", "
          ct[1].to_s(io)
        end
        io << '>'
      when .map?
        io << "Map<"
        if (fields = child_fields) && fields.size >= 2
          # Keys are never nullable, so that goes without saying.
          child_to_s(io, fields[0].with_nullable(true), "key")
          io << ", "
          child_to_s(io, fields[1], "value")
        end
        io << (keys_sorted? ? ", sorted>" : ">")
      when .decimal32?, .decimal64?, .decimal128?, .decimal256?
        io << kind << '(' << (precision || 38_u8) << ", " << (scale || 0_i8) << ')'
      when .interval?
        io << "Interval(" << (interval_unit || IntervalUnit::MonthDayNano) << ')'
      else
        io << kind
      end
    end

    # Writes `name: type`, leaving out a conventional name, and marks non-nullable children.
    private def child_to_s(io : IO, field : Field, conventional_name : String? = nil) : Nil
      io << field.name << ": " unless field.name == conventional_name
      io << field.data_type
      io << " not null" unless field.nullable?
    end
  end
end
