module Arrow
  # Precision unit for `Timestamp` and `Duration` Arrow data types.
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
  # int_t = Arrow::DataType.int64
  # dec_t = Arrow::DataType.decimal128(18, 4)
  # ts_t = Arrow::DataType.timestamp(Arrow::TimeUnit::Microsecond, "UTC")
  # list_t = Arrow::DataType.list(Arrow::DataType.utf8_view)
  #
  # int_t.numeric?                                        # => true
  # dec_t.decimal_scale                                   # => 4
  # list_t.list_element_type == Arrow::DataType.utf8_view # => true
  # ```
  struct DataType
    private FLAG_KEYS_SORTED   = 0x01_u8
    private FLAG_TIME_UNIT     = 0x02_u8
    private FLAG_PRECISION     = 0x04_u8
    private FLAG_SCALE         = 0x08_u8
    private FLAG_INTERVAL_UNIT = 0x10_u8

    # :nodoc:
    class Extra
      getter timezone : String?
      getter child_types : Array(DataType)?
      getter child_names : Array(String)?

      def initialize(
        @timezone : String? = nil,
        @child_types : Array(DataType)? = nil,
        @child_names : Array(String)? = nil,
      )
      end

      def ==(other : Extra) : Bool
        return true if same?(other)
        @timezone == other.timezone &&
          @child_types == other.child_types &&
          @child_names == other.child_names
      end

      def hash(hasher)
        hasher = @timezone.hash(hasher)
        if ct = @child_types
          ct.each { |child| hasher = child.hash(hasher) }
        end
        if cn = @child_names
          cn.each { |name| hasher = name.hash(hasher) }
        end
        hasher
      end
    end

    protected getter packed : UInt64
    protected getter extra : Extra?

    # Creates a new `DataType` with the specified `kind` and optional type parameters.
    # Prefer the factory constructors (`.int64`, `.timestamp`, `.decimal128`, `.list`, etc.)
    # for common types.
    def initialize(
      kind : TypeKind,
      time_unit : TimeUnit? = nil,
      timezone : String? = nil,
      child_types : Array(DataType)? = nil,
      child_names : Array(String)? = nil,
      precision : UInt8? = nil,
      scale : Int8? = nil,
      keys_sorted : Bool = false,
      interval_unit : IntervalUnit? = nil,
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

      @extra = if timezone.nil? && child_types.nil? && child_names.nil?
                 nil
               else
                 Extra.new(timezone, child_types, child_names)
               end
    end

    protected def initialize(*, @packed : UInt64, @extra : Extra? = nil)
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

    # Returns the child `DataType` array for nested types (`List`, `Struct`, `Dictionary`, `Map`), or `nil`.
    @[AlwaysInline]
    def child_types : Array(DataType)?
      @extra.try(&.child_types)
    end

    # Returns the child field names for `List`, `Struct`, or `Map` types, or `nil`.
    @[AlwaysInline]
    def child_names : Array(String)?
      @extra.try(&.child_names)
    end

    # Returns the decimal precision (`1..38`) for `Decimal128` types, or `nil` otherwise.
    @[AlwaysInline]
    def precision : UInt8?
      (((@packed >> 8) & FLAG_PRECISION.to_u64) != 0_u64) ? ((@packed >> 24) & 0xFF_u64).to_u8 : nil
    end

    # Returns the decimal scale (`-38..precision`) for `Decimal128` types, or `nil` otherwise.
    @[AlwaysInline]
    def scale : Int8?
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
      new(packed: TypeKind::Null.value.to_u64)
    end

    # Returns the bit-packed `Boolean` logical data type.
    @[AlwaysInline]
    def self.boolean : DataType
      new(packed: TypeKind::Boolean.value.to_u64)
    end

    # Returns the signed 8-bit integer (`Int8`) data type.
    @[AlwaysInline]
    def self.int8 : DataType
      new(packed: TypeKind::Int8.value.to_u64)
    end

    # Returns the signed 16-bit integer (`Int16`) data type.
    @[AlwaysInline]
    def self.int16 : DataType
      new(packed: TypeKind::Int16.value.to_u64)
    end

    # Returns the signed 32-bit integer (`Int32`) data type.
    @[AlwaysInline]
    def self.int32 : DataType
      new(packed: TypeKind::Int32.value.to_u64)
    end

    # Returns the signed 64-bit integer (`Int64`) data type.
    @[AlwaysInline]
    def self.int64 : DataType
      new(packed: TypeKind::Int64.value.to_u64)
    end

    # Returns the unsigned 8-bit integer (`UInt8`) data type.
    @[AlwaysInline]
    def self.uint8 : DataType
      new(packed: TypeKind::UInt8.value.to_u64)
    end

    # Returns the unsigned 16-bit integer (`UInt16`) data type.
    @[AlwaysInline]
    def self.uint16 : DataType
      new(packed: TypeKind::UInt16.value.to_u64)
    end

    # Returns the unsigned 32-bit integer (`UInt32`) data type.
    @[AlwaysInline]
    def self.uint32 : DataType
      new(packed: TypeKind::UInt32.value.to_u64)
    end

    # Returns the unsigned 64-bit integer (`UInt64`) data type.
    @[AlwaysInline]
    def self.uint64 : DataType
      new(packed: TypeKind::UInt64.value.to_u64)
    end

    # Returns the 32-bit IEEE 754 floating-point (`Float32`) data type.
    @[AlwaysInline]
    def self.float32 : DataType
      new(packed: TypeKind::Float32.value.to_u64)
    end

    # Returns the 64-bit IEEE 754 floating-point (`Float64`) data type.
    @[AlwaysInline]
    def self.float64 : DataType
      new(packed: TypeKind::Float64.value.to_u64)
    end

    # Alias for `.utf8_view` (Arrow German-style UTF-8 string view).
    @[AlwaysInline]
    def self.utf8 : DataType
      new(packed: TypeKind::Utf8View.value.to_u64)
    end

    # Returns the Arrow `Utf8View` (German-style string view) data type.
    @[AlwaysInline]
    def self.utf8_view : DataType
      new(packed: TypeKind::Utf8View.value.to_u64)
    end

    # Returns the Arrow `BinaryView` (German-style binary view) data type.
    @[AlwaysInline]
    def self.binary_view : DataType
      new(packed: TypeKind::BinaryView.value.to_u64)
    end

    # Returns the `Date32` data type (32-bit signed days since Unix epoch).
    @[AlwaysInline]
    def self.date32 : DataType
      new(packed: TypeKind::Date32.value.to_u64)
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

    # Returns a `Struct` data type from ordered `{name, data_type}` field pairs.
    def self.struct_type(fields : Array({String, DataType})) : DataType
      names = Array(String).new(fields.size) { |i| fields[i][0] }
      types = Array(DataType).new(fields.size) { |i| fields[i][1] }
      new(TypeKind::Struct, child_types: types, child_names: names)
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

    # Returns a fixed-precision `Decimal128(precision, scale)` data type
    # (`precision` in `1..38`, `scale` in `-38..precision`).
    def self.decimal128(precision : Int = 38, scale : Int = 0) : DataType
      unless precision >= 1 && precision <= 38
        raise ArgumentError.new("Decimal128 precision must be in 1..38, got #{precision}")
      end
      unless scale >= -38 && scale <= 38 && scale <= precision
        raise ArgumentError.new("Decimal128 scale must be in -38..#{precision}, got #{scale}")
      end
      new(TypeKind::Decimal128, precision: precision.to_u8, scale: scale.to_i8)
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

    # Returns `true` for floating-point types (`Float32`, `Float64`).
    def float? : Bool
      k = kind
      k.float32? || k.float64?
    end

    # Returns `true` if this type is `Decimal128`.
    def decimal128? : Bool
      kind.decimal128?
    end

    # Returns `true` for decimal types (currently `Decimal128`).
    def decimal? : Bool
      decimal128?
    end

    # Returns `true` for numeric types (integers, floats, and decimals).
    def numeric? : Bool
      integer? || float? || decimal128?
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

    # Returns `true` for temporal types (`Date32`, `Timestamp`, `Duration`, `Interval`).
    def temporal? : Bool
      k = kind
      k.date32? || k.timestamp? || k.duration? || k.interval?
    end

    # Returns `true` if this type is `List`.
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

    # Returns `true` for nested types (`List`, `Struct`, `Dictionary`, `Map`).
    def nested? : Bool
      list? || struct? || dictionary? || map?
    end

    # Returns the element `DataType` of a `List` type, raising `TypeError` otherwise.
    def list_element_type : DataType
      unless list? && (ct = child_types) && !ct.empty?
        raise TypeError.new("DataType #{self} is not a List")
      end
      ct[0]
    end

    # Returns the child element field name of a `List` type (defaults to `"item"`).
    def list_element_name : String
      unless list?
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

    # Returns the precision of a `Decimal128` type, raising `TypeError` otherwise.
    def decimal_precision : UInt8
      unless decimal128? && (p = precision)
        raise TypeError.new("DataType #{self} is not a Decimal128")
      end
      p
    end

    # Returns the scale of a `Decimal128` type, raising `TypeError` otherwise.
    def decimal_scale : Int8
      unless decimal128? && (s = scale)
        raise TypeError.new("DataType #{self} is not a Decimal128")
      end
      s
    end

    # Returns the fixed byte width for primitive/temporal/decimal/interval types,
    # or `nil` for variable-width or nested types.
    def primitive_byte_width : Int32?
      case kind
      when .int8?, .uint8?                        then 1
      when .int16?, .uint16?                      then 2
      when .int32?, .uint32?, .float32?, .date32? then 4
      when .int64?, .uint64?, .float64?, .timestamp?, .duration?
        8
      when .decimal128?
        16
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
      when .list?
        io << "List<"
        if ct = child_types
          ct[0].to_s(io) unless ct.empty?
        end
        io << '>'
      when .struct?
        io << "Struct<"
        if (ct = child_types) && (cn = child_names)
          ct.each_with_index do |child_dt, i|
            io << ", " if i > 0
            io << cn[i] << ": "
            child_dt.to_s(io)
          end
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
        if (ct = child_types) && ct.size >= 2
          ct[0].to_s(io)
          io << ", "
          ct[1].to_s(io)
        end
        io << '>'
      when .decimal128?
        io << "Decimal128(" << (precision || 38_u8) << ", " << (scale || 0_i8) << ')'
      when .interval?
        io << "Interval(" << (interval_unit || IntervalUnit::MonthDayNano) << ')'
      else
        io << kind
      end
    end
  end
end
