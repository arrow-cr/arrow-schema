# arrow-schema

Apache Arrow logical data types (`Arrow::DataType`), column field descriptors (`Arrow::Field`), and immutable columnar schemas (`Arrow::Schema`) for Crystal.

## Features

- **Compact Logical Data Types (`Arrow::DataType`, `Arrow::TypeKind`):** Zero-allocation 16-byte packed representation for primitives (`Null`, `Boolean`, `Int8`–`Int64`, `UInt8`–`UInt64`, `Float32`, `Float64`), German-style strings/binary (`Utf8View`, `BinaryView`), temporal types (`Date32`, `Timestamp`, `Duration`, `Interval`), `Decimal128(precision, scale)`, and nested types (`List`, `Struct`, `Dictionary`, `Map`).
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
  Arrow::Field.new("id", Arrow::DataType.int64, nullable: false),
  Arrow::Field.new("name", Arrow::DataType.utf8_view, nullable: true),
  Arrow::Field.new("price", Arrow::DataType.decimal128(12, 2), nullable: false),
  Arrow::Field.new("created_at", Arrow::DataType.timestamp(Arrow::TimeUnit::Microsecond, "UTC")),
  Arrow::Field.new("tags", Arrow::DataType.list(Arrow::DataType.utf8_view)),
])

puts schema.size               # => 5
puts schema.index_of("price")  # => 2
puts schema.field("name")      # => name: Utf8View?

projected = schema.project([0, 2])
puts projected.column_names    # => ["id", "price"]
```

## Testing

```bash
crystal tool format --check src spec
crystal spec
crystal spec -Dexecution_context
```

## License

MIT
