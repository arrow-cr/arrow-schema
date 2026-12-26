require "./spec_helper"

include Arrow

describe Arrow::DataType do
  it "supports primitive, temporal, and interval types with byte widths" do
    DataType.null.null?.should be_true
    DataType.boolean.boolean?.should be_true
    DataType.int8.signed_int?.should be_true
    DataType.int8.primitive_byte_width.should eq(1)
    DataType.uint16.unsigned_int?.should be_true
    DataType.uint16.primitive_byte_width.should eq(2)
    DataType.int32.integer?.should be_true
    DataType.float32.float?.should be_true
    DataType.float64.numeric?.should be_true
    DataType.utf8_view.string?.should be_true
    DataType.utf8.should eq(DataType.utf8_view)
    DataType.binary_view.binary?.should be_true

    ts = DataType.timestamp(TimeUnit::Microsecond, "UTC")
    ts.temporal?.should be_true
    ts.time_unit.should eq(TimeUnit::Microsecond)
    ts.timezone.should eq("UTC")
    ts.primitive_byte_width.should eq(8)
    ts.to_s.should eq("Timestamp(Microsecond, \"UTC\")")

    dur = DataType.duration(TimeUnit::Millisecond)
    dur.temporal?.should be_true
    dur.primitive_byte_width.should eq(8)
    dur.to_s.should eq("Duration(Millisecond)")

    dt_ym = DataType.interval(IntervalUnit::YearMonth)
    dt_dt = DataType.interval(IntervalUnit::DayTime)
    dt_mdn = DataType.interval(IntervalUnit::MonthDayNano)
    dt_ym.interval?.should be_true
    dt_ym.temporal?.should be_true
    dt_ym.primitive_byte_width.should eq(4)
    dt_dt.primitive_byte_width.should eq(8)
    dt_mdn.primitive_byte_width.should eq(16)
    dt_mdn.to_s.should eq("Interval(MonthDayNano)")
  end

  it "supports List, Struct, and Dictionary types with equality and formatting" do
    list_dt = DataType.list(DataType.utf8_view)
    list_dt.list?.should be_true
    list_dt.nested?.should be_true
    list_dt.list_element_type.should eq(DataType.utf8_view)
    list_dt.to_s.should eq("List<Utf8View>")
    list_dt.should eq(DataType.list(DataType.utf8_view))
    list_dt.should_not eq(DataType.list(DataType.int64))

    struct_dt = DataType.struct_type([{"id", DataType.int64}, {"name", DataType.utf8_view}])
    struct_dt.struct?.should be_true
    struct_dt.nested?.should be_true
    struct_dt.struct_fields.should eq([{"id", DataType.int64}, {"name", DataType.utf8_view}])
    struct_dt.to_s.should eq("Struct<id: Int64, name: Utf8View>")
    struct_dt.should eq(DataType.struct_type([{"id", DataType.int64}, {"name", DataType.utf8_view}]))

    dict_dt = DataType.dictionary(DataType.int32, DataType.utf8_view)
    dict_dt.dictionary?.should be_true
    dict_dt.nested?.should be_true
    dict_dt.dict_index_type.should eq(DataType.int32)
    dict_dt.dict_value_type.should eq(DataType.utf8_view)
    dict_dt.to_s.should eq("Dictionary<Int32, Utf8View>")

    DataType.int64.nested?.should be_false
  end

  it "supports Map and Decimal128 types with equality, hashing, validation, and formatting" do
    map_dt = DataType.map(DataType.utf8_view, DataType.int64)
    map_dt.map?.should be_true
    map_dt.nested?.should be_true
    map_dt.map_key_type.should eq(DataType.utf8_view)
    map_dt.map_value_type.should eq(DataType.int64)
    map_dt.map_key_name.should eq("key")
    map_dt.map_value_name.should eq("value")
    map_dt.map_fields.should eq({ {"key", DataType.utf8_view}, {"value", DataType.int64} })
    map_dt.keys_sorted?.should be_false
    map_dt.to_s.should eq("Map<Utf8View, Int64>")
    map_dt.should eq(DataType.map(DataType.utf8_view, DataType.int64))
    map_dt.hash.should eq(DataType.map(DataType.utf8_view, DataType.int64).hash)
    map_dt.should_not eq(DataType.map(DataType.utf8_view, DataType.int64, keys_sorted: true))
    map_dt.should_not eq(DataType.map(DataType.int32, DataType.int64))

    custom_map = DataType.map(DataType.utf8_view, DataType.float64, key_name: "k", value_name: "v", keys_sorted: true)
    custom_map.keys_sorted?.should be_true
    custom_map.map_fields.should eq({ {"k", DataType.utf8_view}, {"v", DataType.float64} })

    dec = DataType.decimal128(18, 2)
    dec.decimal128?.should be_true
    dec.decimal?.should be_true
    dec.numeric?.should be_true
    dec.nested?.should be_false
    dec.precision.should eq(18_u8)
    dec.scale.should eq(2_i8)
    dec.decimal_precision.should eq(18_u8)
    dec.decimal_scale.should eq(2_i8)
    dec.primitive_byte_width.should eq(16)
    dec.to_s.should eq("Decimal128(18, 2)")
    dec.should eq(DataType.decimal128(18, 2))
    dec.hash.should eq(DataType.decimal128(18, 2).hash)
    dec.should_not eq(DataType.decimal128(18, 4))
    dec.should_not eq(DataType.decimal128(10, 2))

    expect_raises(ArgumentError) { DataType.decimal128(0, 0) }
    expect_raises(ArgumentError) { DataType.decimal128(39, 0) }
    expect_raises(ArgumentError) { DataType.decimal128(10, 128) }
    DataType.decimal128(10, 11).scale.should eq(11_i8)
    expect_raises(Arrow::TypeError) { DataType.int64.map_key_type }
    expect_raises(Arrow::TypeError) { DataType.int64.decimal_precision }
  end
end

describe Arrow::Schema do
  it "supports field lookup, qualifiers, metadata, and projection" do
    f0 = Field.new("id", DataType.int64, nullable: false, qualifier: "orders", metadata: {"pk" => "true"})
    f1 = Field.new("region", DataType.utf8_view, nullable: true)
    f2 = Field.new("amount", DataType.decimal128(18, 2), nullable: false)

    f0.qualified_name.should eq("orders.id")
    f0.with_nullable(true).nullable?.should be_true
    f1.with_qualifier("orders").qualified_name.should eq("orders.region")

    schema = Schema.new([f0, f1, f2], metadata: {"version" => "1"})
    schema.size.should eq(3)
    schema.empty?.should be_false
    schema.column_names.should eq(["id", "region", "amount"])
    schema.index_of("region").should eq(1)
    schema.index_of?("missing").should be_nil
    schema.field("amount").should eq(f2)

    expect_raises(Arrow::SchemaError) { schema.index_of("missing") }

    proj = schema.project([2, 0])
    proj.column_names.should eq(["amount", "id"])
    proj.metadata.should eq({"version" => "1"})

    expect_raises(Arrow::IndexOutOfBoundsError) { schema.project([5]) }
  end

  it "maintains hash/== contract for Field and Schema, isolates fields array, and guards negative indices" do
    f1 = Field.new("id", DataType.int64, nullable: false, qualifier: "t", metadata: {"a" => "1"})
    f2 = Field.new("id", DataType.int64, nullable: false, qualifier: "t", metadata: {"b" => "2"})
    f1.should eq(f2)
    f1.hash.should eq(f2.hash)

    set = Set{f1}
    set.includes?(f2).should be_true

    fields = [f1, Field.new("val", DataType.float64)]
    s1 = Schema.new(fields)
    s2 = Schema.new([f2, Field.new("val", DataType.float64)])
    s1.should eq(s2)
    s1.hash.should eq(s2.hash)

    schema_map = {s1 => "ok"}
    schema_map[s2].should eq("ok")

    # Mutating caller's array does not affect Schema
    fields.clear
    s1.size.should eq(2)
    s1.index_of("val").should eq(1)

    s1[-1].should eq(Field.new("val", DataType.float64))
    expect_raises(Arrow::IndexOutOfBoundsError) { s1[-100] }
    expect_raises(Arrow::IndexOutOfBoundsError) { s1[100] }
    expect_raises(Arrow::IndexOutOfBoundsError) { s1[2] }
  end

  it "implements Indexable(Field) with String name overloads and preserved Schema#hash" do
    f0 = Field.new("id", DataType.int64, nullable: false)
    f1 = Field.new("region", DataType.utf8_view, nullable: true)
    f2 = Field.new("amount", DataType.float64, nullable: false)
    schema = Schema.new([f0, f1, f2])

    schema.should be_a(Indexable(Field))

    names = [] of String
    schema.each { |f| names << f.name }
    names.should eq(["id", "region", "amount"])
    schema.map(&.name).should eq(["id", "region", "amount"])

    # Positive, negative, Int64, and []? indexing
    schema[0].should eq(f0)
    schema[-1].should eq(f2)
    schema[-3].should eq(f0)
    schema[1_i64].should eq(f1)
    schema[-2_i64].should eq(f1)
    schema[2]?.should eq(f2)
    schema[-1]?.should eq(f2)
    schema[3]?.should be_nil
    schema[-4]?.should be_nil
    expect_raises(Arrow::IndexOutOfBoundsError) { schema[3_i64] }
    expect_raises(Arrow::IndexOutOfBoundsError) { schema[-4_i64] }

    # String name overloads for index / includes? plus Field overloads
    schema.index("region").should eq(1)
    schema.index("missing").should be_nil
    schema.includes?("amount").should be_true
    schema.includes?("missing").should be_false
    schema.index(f1).should eq(1)
    schema.includes?(f2).should be_true

    # Schema#hash matches fields hash (value semantics preserved)
    schema2 = Schema.new([f0, f1, f2])
    schema.hash.should eq(schema2.hash)
    schema.hash.should eq([f0, f1, f2].hash)
  end

  it "defaults Interval DataType unit to MonthDayNano and validates dictionary index types" do
    raw_interval = DataType.new(TypeKind::Interval)
    raw_interval.should eq(DataType.interval(IntervalUnit::MonthDayNano))
    raw_interval.hash.should eq(DataType.interval(IntervalUnit::MonthDayNano).hash)
    raw_interval.interval_unit.should eq(IntervalUnit::MonthDayNano)

    DataType.dictionary(DataType.uint16, DataType.utf8_view).dict_index_type.should eq(DataType.uint16)
    expect_raises(ArgumentError) { DataType.dictionary(DataType.utf8_view, DataType.int64) }
    expect_raises(ArgumentError) { DataType.dictionary(DataType.float64, DataType.utf8_view) }
  end
end

describe Arrow::TimeUnit do
  it "parses names case-insensitively with from_name? and formats short_name" do
    ["s", "S", "second", "Second", "SECOND", "seconds", "Seconds"].each do |name|
      TimeUnit.from_name?(name).should eq(TimeUnit::Second)
    end
    ["ms", "MS", "millisecond", "Millisecond", "milliseconds", "MILLISECONDS"].each do |name|
      TimeUnit.from_name?(name).should eq(TimeUnit::Millisecond)
    end
    ["us", "US", "microsecond", "Microsecond", "microseconds", "MICROSECONDS"].each do |name|
      TimeUnit.from_name?(name).should eq(TimeUnit::Microsecond)
    end
    ["ns", "NS", "nanosecond", "Nanosecond", "nanoseconds", "NANOSECONDS"].each do |name|
      TimeUnit.from_name?(name).should eq(TimeUnit::Nanosecond)
    end

    TimeUnit.from_name?(nil).should be_nil
    TimeUnit.from_name?("").should be_nil
    TimeUnit.from_name?("sec").should be_nil
    TimeUnit.from_name?("minute").should be_nil

    TimeUnit::Second.short_name.should eq("s")
    TimeUnit::Millisecond.short_name.should eq("ms")
    TimeUnit::Microsecond.short_name.should eq("us")
    TimeUnit::Nanosecond.short_name.should eq("ns")

    TimeUnit.each do |u|
      TimeUnit.from_name?(u.short_name).should eq(u)
    end
  end
end
