require "./spec_helper"

private alias DT = Arrow::DataType
private alias F = Arrow::Field

private def every_type : Array(DT)
  int = DT.int32
  [
    DT.float16, DT.date64, DT.time32(Arrow::TimeUnit::Second), DT.time32(Arrow::TimeUnit::Millisecond),
    DT.time64(Arrow::TimeUnit::Microsecond), DT.time64(Arrow::TimeUnit::Nanosecond),
    DT.decimal32(5, 2), DT.decimal64(5, 2), DT.decimal128(5, 2), DT.decimal256(5, 2), DT.decimal256(5, 3),
    DT.fixed_size_binary(0), DT.fixed_size_binary(16), DT.fixed_size_binary(Int32::MAX),
    DT.list(int), DT.list(F.new("item", int, nullable: false)), DT.list(int, "element"),
    DT.list_view(int), DT.list_view(F.new("item", int, nullable: false)),
    DT.fixed_size_list(int, 3), DT.fixed_size_list(int, 4), DT.fixed_size_list(F.new("item", int, nullable: false), 3),
    DT.struct_type([{"a", int}]), DT.struct_type([F.new("a", int, nullable: false)]), DT.struct_type([] of F),
    DT.map(int, int), DT.map(F.new("key", int), F.new("value", int, nullable: false)), DT.map(int, int, keys_sorted: true),
    DT.union([F.new("a", int), F.new("b", DT.utf8)]),
    DT.union([F.new("a", int), F.new("b", DT.utf8)], Arrow::UnionMode::Dense),
    DT.union([F.new("a", int), F.new("b", DT.utf8)], type_ids: [5_i8, 0_i8]),
    DT.run_end_encoded(DT.utf8), DT.run_end_encoded(DT.utf8, DT.int64),
    DT.run_end_encoded(F.new("values", DT.utf8, nullable: false)),
    DT.dictionary(int, DT.utf8),
  ]
end

describe "Arrow::DataType completeness" do
  it "keeps the metadata of dictionary values" do
    metadata = {"ARROW:extension:name" => "arrow.uuid"}
    values = F.new("values", DT.fixed_size_binary(16), metadata: metadata)
    type = DT.dictionary(DT.int16, values)
    plain = DT.dictionary(DT.int16, DT.fixed_size_binary(16))
    type.dict_value_type.should eq(DT.fixed_size_binary(16))
    type.dict_value_field.metadata.should eq(metadata)
    type.child_fields.should be_nil
    type.to_s.should eq(plain.to_s)
    type.should eq(plain)
    type.hash.should eq(plain.hash)
    type.same_layout?(plain).should be_true
    type.equals_with_metadata?(plain).should be_false
    type.equals_with_metadata?(DT.dictionary(DT.int16, values)).should be_true
    DT.list(type).equals_with_metadata?(DT.list(plain)).should be_false
    plain.dict_value_field.metadata.should be_nil
    # No metadata and empty metadata are the same, as they are for fields.
    empty = DT.dictionary(DT.int16, F.new("values", DT.fixed_size_binary(16), metadata: {} of String => String))
    empty.equals_with_metadata?(plain).should be_true
    plain.equals_with_metadata?(empty).should be_true
    plain.dict_value_field.nullable?.should be_true
    expect_raises(Arrow::TypeError) { DT.int32.dict_value_field }
    expect_raises(ArgumentError) { DT.dictionary(DT.utf8, values) }
  end

  it "stays 16 bytes" do
    sizeof(DT).should eq(16)
  end

  it "gives every distinct type its own identity, hash and text" do
    types = every_type
    types.each_with_index do |a, i|
      every_type.each_with_index do |b, j|
        (a == b).should eq(i == j), "#{a} == #{b}"
        a.hash.should eq(b.hash) if i == j
      end
    end
    types.map(&.hash).uniq!.size.should eq(types.size)
    types.map(&.to_s).uniq!.size.should eq(types.size)
  end

  it "classifies the additional types" do
    DT.float16.float?.should be_true
    DT.float16.numeric?.should be_true
    DT.float16.primitive_byte_width.should eq(2)
    DT.date64.date?.should be_true
    DT.date64.temporal?.should be_true
    DT.date64.primitive_byte_width.should eq(8)
    DT.time(Arrow::TimeUnit::Millisecond).should eq(DT.time32(Arrow::TimeUnit::Millisecond))
    DT.time(Arrow::TimeUnit::Microsecond).should eq(DT.time64(Arrow::TimeUnit::Microsecond))
    DT.time32.time?.should be_true
    DT.time32.primitive_byte_width.should eq(4)
    DT.time64.primitive_byte_width.should eq(8)
    DT.time64.to_s.should eq("Time64(Nanosecond)")
    expect_raises(ArgumentError) { DT.time32(Arrow::TimeUnit::Nanosecond) }
    expect_raises(ArgumentError) { DT.time64(Arrow::TimeUnit::Second) }
  end

  it "accepts every precision and scale Arrow allows for each decimal width" do
    { {DT.decimal32(9, 12), 4}, {DT.decimal64(18, -3), 8}, {DT.decimal128(5, 7), 16}, {DT.decimal256(76, -128), 32} }.each do |type, width|
      type.decimal?.should be_true
      type.numeric?.should be_true
      type.primitive_byte_width.should eq(width)
    end
    DT.decimal32(9, 12).decimal_scale.should eq(12)
    DT.decimal256(76, -128).decimal_scale.should eq(-128)
    DT.decimal256.decimal_precision.should eq(76)
    DT.decimal256.decimal128?.should be_false
    {DT.decimal32, DT.decimal64, DT.decimal128, DT.decimal256}.map { |type| {type.decimal32?, type.decimal64?, type.decimal256?} }.should eq(
      { {true, false, false}, {false, true, false}, {false, false, false}, {false, false, true} })
    DT.decimal(38, 1).should eq(DT.decimal128(38, 1))
    DT.decimal(39, 1).should eq(DT.decimal256(39, 1))
    expect_raises(ArgumentError) { DT.decimal32(10) }
    expect_raises(ArgumentError) { DT.decimal64(19) }
    expect_raises(ArgumentError) { DT.decimal256(77) }
    expect_raises(ArgumentError) { DT.decimal256(0) }
  end

  it "keeps fixed sizes apart from other parameters" do
    binary = DT.fixed_size_binary(Int32::MAX)
    binary.fixed_size.should eq(Int32::MAX)
    binary.scale.should be_nil
    binary.interval_unit.should be_nil
    binary.primitive_byte_width.should be_nil
    list = DT.fixed_size_list(DT.float32, 768)
    list.fixed_size.should eq(768)
    list.list_like?.should be_true
    list.list?.should be_false
    list.list_element_type.should eq(DT.float32)
    list.to_s.should eq("FixedSizeList<Float32, 768>")
    DT.decimal128(5, 2).fixed_size.should be_nil
    list.fixed_list_size.should eq(768)
    binary.fixed_byte_width.should eq(Int32::MAX)
    expect_raises(Arrow::TypeError) { list.fixed_byte_width }
    expect_raises(Arrow::TypeError) { binary.fixed_list_size }
    expect_raises(ArgumentError) { DT.fixed_size_binary(-1) }
    expect_raises(ArgumentError) { DT.fixed_size_list(DT.int8, -1) }
  end

  it "describes unions" do
    union = DT.union([F.new("i", DT.int64), F.new("s", DT.utf8, nullable: false)], Arrow::UnionMode::Dense, [3_i8, 7_i8])
    union.union?.should be_true
    union.nested?.should be_true
    union.union_mode.should eq(Arrow::UnionMode::Dense)
    union.union_type_ids.should eq([3_i8, 7_i8])
    union.to_s.should eq("DenseUnion<3=i: Int64, 7=s: Utf8View not null>")
    DT.union([F.new("i", DT.int64)]).union_type_ids.should eq([0_i8])
    DT.int64.union_mode.should be_nil
    fields = [F.new("i", DT.int64), F.new("s", DT.utf8)]
    expect_raises(ArgumentError) { DT.union(fields, type_ids: [1_i8]) }
    expect_raises(ArgumentError) { DT.union(fields, type_ids: [1_i8, 1_i8]) }
    expect_raises(ArgumentError) { DT.union(fields, type_ids: [1_i8, -1_i8]) }
    expect_raises(ArgumentError) { DT.union(Array.new(129) { |i| F.new("f#{i}", DT.int8) }) }
  end

  it "describes run-end encoding" do
    ree = DT.run_end_encoded(DT.utf8, DT.int16)
    ree.run_end_type.should eq(DT.int16)
    ree.run_value_type.should eq(DT.utf8)
    ree.child_field(0).nullable?.should be_false
    ree.to_s.should eq("RunEndEncoded<Int16, Utf8View>")
    expect_raises(ArgumentError) { DT.run_end_encoded(DT.utf8, DT.uint32) }
    expect_raises(Arrow::TypeError) { DT.int8.run_end_type }
  end
end

describe "Arrow::DataType child fields" do
  it "derives nullable fields from bare types, except map keys" do
    DT.list(DT.int8).child_fields.should eq([F.new("item", DT.int8)])
    DT.list(DT.int8).should eq(DT.list(F.new("item", DT.int8)))
    DT.list(DT.int8).hash.should eq(DT.list(F.new("item", DT.int8)).hash)
    DT.struct_type([{"a", DT.int8}]).should eq(DT.struct_type([F.new("a", DT.int8)]))
    DT.map(DT.utf8, DT.int8).child_fields.should eq([F.new("key", DT.utf8, nullable: false), F.new("value", DT.int8)])
    # A nullable key is not a thing in Arrow, so both spellings are one type.
    DT.map(F.new("key", DT.utf8), F.new("value", DT.int8)).should eq(DT.map(DT.utf8, DT.int8))
    DT.dictionary.child_fields.should be_nil
    DT.int8.child_fields.should be_nil
    DT.new(Arrow::TypeKind::List, child_types: [DT.int8]).should eq(DT.list(DT.int8))
    expect_raises(Arrow::TypeError) { DT.int8.child_field }
  end

  it "carries nullability and metadata of children" do
    id = F.new("id", DT.int64, nullable: false, metadata: {"PARQUET:field_id" => "3"})
    type = DT.struct_type([id, F.new("name", DT.utf8)])
    type.child_field(0).metadata.should eq({"PARQUET:field_id" => "3"})
    type.child_field(0).nullable?.should be_false
    type.struct_fields.should eq([{"id", DT.int64}, {"name", DT.utf8}])
    type.child_types.should eq([DT.int64, DT.utf8])
    type.child_names.should eq(["id", "name"])
    type.to_s.should eq("Struct<id: Int64 not null, name: Utf8View>")

    type.should_not eq(DT.struct_type([{"id", DT.int64}, {"name", DT.utf8}]))
    plain = DT.struct_type([id.with_metadata(nil), F.new("name", DT.utf8)])
    plain.should eq(type)
    plain.hash.should eq(type.hash)
    type.equals_with_metadata?(plain).should be_false
    type.equals_with_metadata?(type).should be_true
    DT.list(type).equals_with_metadata?(DT.list(plain)).should be_false
    DT.dictionary(DT.int32, type).equals_with_metadata?(DT.dictionary(DT.int32, plain)).should be_false
  end

  it "compares layouts regardless of child labels" do
    a = DT.list(F.new("element", DT.struct_type([F.new("x", DT.int8, nullable: false)]), nullable: false))
    b = DT.list(DT.struct_type([{"y", DT.int8}]))
    a.same_layout?(b).should be_true
    a.same_layout?(DT.list(DT.struct_type([{"y", DT.int16}]))).should be_false
    a.same_layout?(DT.list_view(DT.struct_type([{"y", DT.int8}]))).should be_false
    DT.timestamp(Arrow::TimeUnit::Second, "UTC").same_layout?(DT.timestamp(Arrow::TimeUnit::Second)).should be_false
  end

  it "does not alias the arrays it was built from" do
    fields = [F.new("a", DT.int8)]
    ids = [4_i8]
    type = DT.union(fields, type_ids: ids)
    fields.clear
    ids[0] = 9_i8
    type.child_fields.not_nil!.size.should eq(1)
    type.union_type_ids.should eq([4_i8])
  end
end

describe "Arrow::Field and Arrow::Schema metadata" do
  it "copies fields with one part replaced" do
    field = F.new("a", DT.int8, nullable: false, qualifier: "t", metadata: {"k" => "v"})
    field.with_name("b").should eq(F.new("b", DT.int8, nullable: false, qualifier: "t"))
    field.with_name("b").metadata.should eq({"k" => "v"})
    field.with_data_type(DT.utf8).data_type.should eq(DT.utf8)
    field.with_metadata({"x" => "y"}).metadata.should eq({"x" => "y"})
  end

  it "compares metadata on request" do
    a = Arrow::Schema.new([F.new("a", DT.int8, metadata: {"k" => "v"})], {"s" => "1"})
    a.equals_with_metadata?(Arrow::Schema.new([F.new("a", DT.int8, metadata: {"k" => "v"})], {"s" => "1"})).should be_true
    a.equals_with_metadata?(Arrow::Schema.new([F.new("a", DT.int8)], {"s" => "1"})).should be_false
    a.equals_with_metadata?(Arrow::Schema.new([F.new("a", DT.int8, metadata: {"k" => "v"})])).should be_false
    F.new("a", DT.int8, metadata: {} of String => String).equals_with_metadata?(F.new("a", DT.int8)).should be_true
  end
end

describe "Arrow::DataType constants and nested builders" do
  it "exposes constants matching every parameterless factory method" do
    DT::Null.should eq(DT.null)
    DT::Boolean.should eq(DT.boolean)
    DT::Int8.should eq(DT.int8)
    DT::Int16.should eq(DT.int16)
    DT::Int32.should eq(DT.int32)
    DT::Int64.should eq(DT.int64)
    DT::UInt8.should eq(DT.uint8)
    DT::UInt16.should eq(DT.uint16)
    DT::UInt32.should eq(DT.uint32)
    DT::UInt64.should eq(DT.uint64)
    DT::Float16.should eq(DT.float16)
    DT::Float32.should eq(DT.float32)
    DT::Float64.should eq(DT.float64)
    DT::Utf8.should eq(DT.utf8)
    DT::Utf8View.should eq(DT.utf8_view)
    DT::BinaryView.should eq(DT.binary_view)
    DT::Date32.should eq(DT.date32)
    DT::Date64.should eq(DT.date64)

    matched = case DT::Float64
              when DT::Int64   then :int
              when DT::Float64 then :float
              else                  :other
              end
    matched.should eq(:float)
  end

  it "exposes nested builders matching every parameterized factory method" do
    DT::Time32.new.should eq(DT.time32)
    DT::Time32.new(:second).should eq(DT.time32(Arrow::TimeUnit::Second))
    DT::Time64.new.should eq(DT.time64)
    DT::Time64.new(:microsecond).should eq(DT.time64(Arrow::TimeUnit::Microsecond))
    DT::Time.new(:millisecond).should eq(DT.time(Arrow::TimeUnit::Millisecond))
    DT::Time.new(:nanosecond).should eq(DT.time(Arrow::TimeUnit::Nanosecond))
    DT::Timestamp.new.should eq(DT.timestamp)
    DT::Timestamp.new(:microsecond, "UTC").should eq(DT.timestamp(Arrow::TimeUnit::Microsecond, "UTC"))
    DT::Duration.new(:millisecond).should eq(DT.duration(Arrow::TimeUnit::Millisecond))
    DT::Interval.new(:day_time).should eq(DT.interval(Arrow::IntervalUnit::DayTime))
    DT::List.new(DT::Utf8View).should eq(DT.list(DT.utf8_view))
    DT::List.new(F.new("el", DT::Int64, nullable: false)).should eq(DT.list(F.new("el", DT.int64, nullable: false)))
    DT::ListView.new(DT::Int32).should eq(DT.list_view(DT.int32))
    DT::ListView.new(F.new("el", DT::Int32)).should eq(DT.list_view(F.new("el", DT.int32)))
    DT::FixedSizeList.new(DT::Float32, 4).should eq(DT.fixed_size_list(DT.float32, 4))
    DT::FixedSizeList.new(F.new("el", DT::Float32, nullable: false), 4).should eq(DT.fixed_size_list(F.new("el", DT.float32, nullable: false), 4))
    DT::FixedSizeBinary.new(16).should eq(DT.fixed_size_binary(16))
    DT::Struct.new([{"a", DT::Int64}]).should eq(DT.struct_type([{"a", DT.int64}]))
    DT::Struct.new([F.new("a", DT::Int64, nullable: false)]).should eq(DT.struct_type([F.new("a", DT.int64, nullable: false)]))
    DT::Union.new([F.new("a", DT::Int64)], :dense, [2_i8]).should eq(DT.union([F.new("a", DT.int64)], Arrow::UnionMode::Dense, [2_i8]))
    DT::RunEndEncoded.new(DT::Utf8, DT::Int64).should eq(DT.run_end_encoded(DT.utf8, DT.int64))
    DT::RunEndEncoded.new(F.new("values", DT::Utf8, nullable: false)).should eq(DT.run_end_encoded(F.new("values", DT.utf8, nullable: false)))
    DT::Dictionary.new.should eq(DT.dictionary)
    DT::Dictionary.new(DT::Int16, F.new("v", DT::Utf8)).should eq(DT.dictionary(DT.int16, F.new("v", DT.utf8)))
    DT::Map.new(DT::Utf8, DT::Int64, keys_sorted: true).should eq(DT.map(DT.utf8, DT.int64, keys_sorted: true))
    DT::Map.new(F.new("k", DT::Utf8), F.new("v", DT::Int64)).should eq(DT.map(F.new("k", DT.utf8), F.new("v", DT.int64)))
    DT::Decimal32.new(9, 2).should eq(DT.decimal32(9, 2))
    DT::Decimal64.new(18, 4).should eq(DT.decimal64(18, 4))
    DT::Decimal128.new(38, 6).should eq(DT.decimal128(38, 6))
    DT::Decimal256.new(76, 8).should eq(DT.decimal256(76, 8))
    DT::Decimal.new(20, 4).should eq(DT.decimal(20, 4))
  end
end
