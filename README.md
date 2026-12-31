# arrow-schema

Apache Arrow logical data types (`Arrow::DataType`), column field descriptors (`Arrow::Field`), and immutable columnar schemas (`Arrow::Schema`) for Crystal.

## Features

- **Compact Logical Data Types (`Arrow::DataType`, `Arrow::TypeKind`):** Zero-allocation 16-byte packed representation for primitives (`Null`, `Boolean`, `Int8`–`Int64`, `UInt8`–`UInt64`, `Float16`–`Float64`), German-style strings/binary (`Utf8View`, `BinaryView`), `FixedSizeBinary(n)`, temporal types (`Date32`, `Date64`, `Time32`, `Time64`, `Timestamp`, `Duration`, `Interval`), `Decimal32`/`64`/`128`/`256(precision, scale)` (any scale from -128 to 127), and nested types (`List`, `ListView`, `FixedSizeList`, `Struct`, `Map`, sparse and dense `Union`, `Dictionary`, `RunEndEncoded`).
- **Child Fields:** Nested types are built from plain `DataType`s or from full `Arrow::Field`s with name, nullability, and metadata, and give them back with `child_fields`. Equality includes names and nullability; `equals_with_metadata?` is stricter and `same_layout?` ignores all labels. A dictionary type built from a value `Field` keeps it, metadata included, in `dict_value_field`.
- **Temporal & Interval Units (`Arrow::TimeUnit`, `Arrow::IntervalUnit`):** Supports `Second`, `Millisecond`, `Microsecond`, and `Nanosecond` (with `from_name?` / `short_name` helpers) as well as `YearMonth`, `DayTime`, and `MonthDayNano` intervals.
- **Qualified & Metadata-Bearing Fields (`Arrow::Field`):** Represents a column name, `DataType`, nullability flag, optional table/alias `qualifier`, and optional key-value `metadata`, with immutable helpers `with_qualifier` and `with_nullable`.
- **Immutable `Indexable` Schemas (`Arrow::Schema`):** Implements `Indexable(Arrow::Field)` with lazy, thread-safe O(1) name-to-index lookup (`index_of`, `index_of?`, `index`, `includes?`, `field`), `column_names`, and zero-copy field projection (`project`).

## Installation

Add this to your application's `shard.yml`:

```yaml
dependencies:
  arrow-schema:
    github: arrow-cr/arrow-schema
    version: ~> 1.0.0
```

## Quick Example

```crystal
require "arrow-schema"

schema = Arrow::Schema.new([
  Arrow::Field.new("id", Arrow::DataType::Int64, nullable: false),
  Arrow::Field.new("name", Arrow::DataType::Utf8View, nullable: true),
  Arrow::Field.new("price", Arrow::DataType::Decimal128.new(12, 2), nullable: false),
  Arrow::Field.new("created_at", Arrow::DataType::Timestamp.new(:microsecond, "UTC")),
  Arrow::Field.new("tags", Arrow::DataType::List.new(Arrow::DataType::Utf8View)),
])

puts schema.size               # => 5
puts schema.index_of("price")  # => 2
puts schema.field("name")      # => name: Utf8View?

projected = schema.project([0, 2])
puts projected.column_names    # => ["id", "price"]
```

### Nested types

```crystal
element = Arrow::Field.new("element", Arrow::DataType::Float32, nullable: false)
vector = Arrow::DataType::FixedSizeList.new(element, 768)
puts vector                       # => FixedSizeList<element: Float32 not null, 768>
puts vector.child_field.nullable? # => false

event = Arrow::DataType::Union.new([
  Arrow::Field.new("click", Arrow::DataType::Int64),
  Arrow::Field.new("text", Arrow::DataType::Utf8),
], Arrow::UnionMode::Dense)
puts event.union_type_ids # => [0, 1]
```

## Testing

```bash
crystal tool format --check src spec
crystal spec
crystal spec -Dexecution_context
crystal spec --release -Darrow_gc_stress # finds buffers used after they were garbage-collected
```

## License

MIT
