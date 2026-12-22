module Arrow
  enum TimeUnit : UInt8
    Second
    Millisecond
    Microsecond
    Nanosecond
  end

  enum IntervalUnit : UInt8
    YearMonth
    DayTime
    MonthDayNano
  end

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

    def uint8? : Bool
      u_int8?
    end

    def uint16? : Bool
      u_int16?
    end

    def uint32? : Bool
      u_int32?
    end

    def uint64? : Bool
      u_int64?
    end
  end

  # Arrow-compatible logical data type descriptor.
  struct DataType
    getter kind : TypeKind
    getter time_unit : TimeUnit?
    getter timezone : String?
    getter child_types : Array(DataType)?
    getter child_names : Array(String)?
    getter precision : UInt8?
    getter scale : Int8?
    getter? keys_sorted : Bool
    getter interval_unit : IntervalUnit?

    def initialize(
      @kind : TypeKind,
      @time_unit : TimeUnit? = nil,
      @timezone : String? = nil,
      @child_types : Array(DataType)? = nil,
      @child_names : Array(String)? = nil,
      @precision : UInt8? = nil,
      @scale : Int8? = nil,
      @keys_sorted : Bool = false,
      @interval_unit : IntervalUnit? = nil,
    )
      if @kind.interval? && @interval_unit.nil?
        @interval_unit = IntervalUnit::MonthDayNano
      end
    end

    def self.null : DataType
      new(TypeKind::Null)
    end

    def self.boolean : DataType
      new(TypeKind::Boolean)
    end

    def self.int8 : DataType
      new(TypeKind::Int8)
    end

    def self.int16 : DataType
      new(TypeKind::Int16)
    end

    def self.int32 : DataType
      new(TypeKind::Int32)
    end

    def self.int64 : DataType
      new(TypeKind::Int64)
    end

    def self.uint8 : DataType
      new(TypeKind::UInt8)
    end

    def self.uint16 : DataType
      new(TypeKind::UInt16)
    end

    def self.uint32 : DataType
      new(TypeKind::UInt32)
    end

    def self.uint64 : DataType
      new(TypeKind::UInt64)
    end

    def self.float32 : DataType
      new(TypeKind::Float32)
    end

    def self.float64 : DataType
      new(TypeKind::Float64)
    end

    def self.utf8 : DataType
      new(TypeKind::Utf8View)
    end

    def self.utf8_view : DataType
      new(TypeKind::Utf8View)
    end

    def self.binary_view : DataType
      new(TypeKind::BinaryView)
    end

    def self.date32 : DataType
      new(TypeKind::Date32)
    end

    def self.timestamp(unit : TimeUnit = TimeUnit::Nanosecond, timezone : String? = nil) : DataType
      new(TypeKind::Timestamp, time_unit: unit, timezone: timezone)
    end

    def self.duration(unit : TimeUnit = TimeUnit::Nanosecond) : DataType
      new(TypeKind::Duration, time_unit: unit)
    end

    def self.interval(unit : IntervalUnit = IntervalUnit::MonthDayNano) : DataType
      new(TypeKind::Interval, interval_unit: unit)
    end

    def self.list(element_type : DataType, element_name : String = "item") : DataType
      new(TypeKind::List, child_types: [element_type], child_names: [element_name])
    end

    def self.struct_type(fields : Array({String, DataType})) : DataType
      names = Array(String).new(fields.size) { |i| fields[i][0] }
      types = Array(DataType).new(fields.size) { |i| fields[i][1] }
      new(TypeKind::Struct, child_types: types, child_names: names)
    end

    def self.dictionary(
      index_type : DataType = DataType.int32,
      value_type : DataType = DataType.utf8_view,
    ) : DataType
      unless index_type.integer?
        raise ArgumentError.new("Dictionary index type must be an integer type, got #{index_type}")
      end
      new(TypeKind::Dictionary, child_types: [index_type, value_type])
    end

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

    def self.decimal128(precision : Int = 38, scale : Int = 0) : DataType
      unless precision >= 1 && precision <= 38
        raise ArgumentError.new("Decimal128 precision must be in 1..38, got #{precision}")
      end
      unless scale >= -38 && scale <= 38 && scale <= precision
        raise ArgumentError.new("Decimal128 scale must be in -38..#{precision}, got #{scale}")
      end
      new(TypeKind::Decimal128, precision: precision.to_u8, scale: scale.to_i8)
    end

    def signed_int? : Bool
      @kind.int8? || @kind.int16? || @kind.int32? || @kind.int64?
    end

    def unsigned_int? : Bool
      @kind.uint8? || @kind.uint16? || @kind.uint32? || @kind.uint64?
    end

    def integer? : Bool
      signed_int? || unsigned_int?
    end

    def float? : Bool
      @kind.float32? || @kind.float64?
    end

    def decimal128? : Bool
      @kind.decimal128?
    end

    def decimal? : Bool
      decimal128?
    end

    def numeric? : Bool
      integer? || float? || decimal128?
    end

    def null? : Bool
      @kind.null?
    end

    def boolean? : Bool
      @kind.boolean?
    end

    def string? : Bool
      @kind.utf8_view?
    end

    def binary? : Bool
      @kind.binary_view?
    end

    def interval? : Bool
      @kind.interval?
    end

    def temporal? : Bool
      @kind.date32? || @kind.timestamp? || @kind.duration? || @kind.interval?
    end

    def list? : Bool
      @kind.list?
    end

    def struct? : Bool
      @kind.struct?
    end

    def dictionary? : Bool
      @kind.dictionary?
    end

    def map? : Bool
      @kind.map?
    end

    def nested? : Bool
      list? || struct? || dictionary? || map?
    end

    def list_element_type : DataType
      unless list? && (ct = @child_types) && !ct.empty?
        raise TypeError.new("DataType #{self} is not a List")
      end
      ct[0]
    end

    def list_element_name : String
      unless list?
        raise TypeError.new("DataType #{self} is not a List")
      end
      @child_names.try(&.first?) || "item"
    end

    def struct_fields : Array({String, DataType})
      unless struct? && (ct = @child_types) && (cn = @child_names)
        raise TypeError.new("DataType #{self} is not a Struct")
      end
      Array({String, DataType}).new(ct.size) { |i| {cn[i], ct[i]} }
    end

    def dict_index_type : DataType
      unless dictionary? && (ct = @child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Dictionary")
      end
      ct[0]
    end

    def dict_value_type : DataType
      unless dictionary? && (ct = @child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Dictionary")
      end
      ct[1]
    end

    def map_key_type : DataType
      unless map? && (ct = @child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Map")
      end
      ct[0]
    end

    def map_value_type : DataType
      unless map? && (ct = @child_types) && ct.size >= 2
        raise TypeError.new("DataType #{self} is not a Map")
      end
      ct[1]
    end

    def map_key_name : String
      unless map?
        raise TypeError.new("DataType #{self} is not a Map")
      end
      @child_names.try(&.[0]?) || "key"
    end

    def map_value_name : String
      unless map?
        raise TypeError.new("DataType #{self} is not a Map")
      end
      @child_names.try(&.[1]?) || "value"
    end

    def map_fields : Tuple(Tuple(String, DataType), Tuple(String, DataType))
      { {map_key_name, map_key_type}, {map_value_name, map_value_type} }
    end

    def decimal_precision : UInt8
      unless decimal128? && (p = @precision)
        raise TypeError.new("DataType #{self} is not a Decimal128")
      end
      p
    end

    def decimal_scale : Int8
      unless decimal128? && (s = @scale)
        raise TypeError.new("DataType #{self} is not a Decimal128")
      end
      s
    end

    def primitive_byte_width : Int32?
      case @kind
      when .int8?, .uint8?                        then 1
      when .int16?, .uint16?                      then 2
      when .int32?, .uint32?, .float32?, .date32? then 4
      when .int64?, .uint64?, .float64?, .timestamp?, .duration?
        8
      when .decimal128?
        16
      when .interval?
        case (@interval_unit || IntervalUnit::MonthDayNano)
        when .year_month?     then 4
        when .day_time?       then 8
        when .month_day_nano? then 16
        end
      else
        nil
      end
    end

    def ==(other : DataType) : Bool
      @kind == other.kind &&
        @time_unit == other.time_unit &&
        @timezone == other.timezone &&
        @child_types == other.child_types &&
        @child_names == other.child_names &&
        @precision == other.precision &&
        @scale == other.scale &&
        @keys_sorted == other.keys_sorted? &&
        @interval_unit == other.interval_unit
    end

    def hash(hasher)
      hasher = @kind.hash(hasher)
      hasher = @time_unit.hash(hasher)
      hasher = @timezone.hash(hasher)
      if ct = @child_types
        ct.each { |child| hasher = child.hash(hasher) }
      end
      if cn = @child_names
        cn.each { |name| hasher = name.hash(hasher) }
      end
      hasher = @precision.hash(hasher)
      hasher = @scale.hash(hasher)
      hasher = @keys_sorted.hash(hasher)
      hasher = @interval_unit.hash(hasher)
      hasher
    end

    def to_s(io : IO) : Nil
      case @kind
      when .timestamp?
        io << "Timestamp(" << @time_unit
        if tz = @timezone
          io << ", " << tz.inspect
        end
        io << ')'
      when .duration?
        io << "Duration(" << @time_unit << ')'
      when .list?
        io << "List<"
        if ct = @child_types
          ct[0].to_s(io) unless ct.empty?
        end
        io << '>'
      when .struct?
        io << "Struct<"
        if (ct = @child_types) && (cn = @child_names)
          ct.each_with_index do |child_dt, i|
            io << ", " if i > 0
            io << cn[i] << ": "
            child_dt.to_s(io)
          end
        end
        io << '>'
      when .dictionary?
        io << "Dictionary<"
        if (ct = @child_types) && ct.size >= 2
          ct[0].to_s(io)
          io << ", "
          ct[1].to_s(io)
        end
        io << '>'
      when .map?
        io << "Map<"
        if (ct = @child_types) && ct.size >= 2
          ct[0].to_s(io)
          io << ", "
          ct[1].to_s(io)
        end
        io << '>'
      when .decimal128?
        io << "Decimal128(" << (@precision || 38_u8) << ", " << (@scale || 0_i8) << ')'
      when .interval?
        io << "Interval(" << (@interval_unit || IntervalUnit::MonthDayNano) << ')'
      else
        io << @kind
      end
    end
  end
end
