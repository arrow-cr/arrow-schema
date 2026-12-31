require "./data_type"

module Arrow
  # A single column definition in a `Schema`.
  # Carries an optional `qualifier` (e.g., table or alias name) so the same
  # schema type serves both raw columnar batches and multi-table SQL plans.
  #
  # ```
  # field = Arrow::Field.new("amount", Arrow::DataType::Float64, nullable: false, qualifier: "orders")
  # field.qualified_name # => "orders.amount"
  # ```
  struct Field
    # :nodoc:
    class Extra
      getter qualifier : String?
      getter metadata : Hash(String, String)?

      def initialize(@qualifier : String? = nil, @metadata : Hash(String, String)? = nil)
      end
    end

    # Unqualified column name.
    getter name : String
    # Logical Arrow data type of this column.
    getter data_type : DataType
    # Whether this column may contain null values.
    getter? nullable : Bool

    protected getter extra : Extra?

    # Creates a new `Field` with `name`, `data_type`, nullability, and optional `qualifier`/`metadata`.
    def initialize(
      @name : String,
      @data_type : DataType,
      @nullable : Bool = true,
      qualifier : String? = nil,
      metadata : Hash(String, String)? = nil,
    )
      @extra = (qualifier.nil? && metadata.nil?) ? nil : Extra.new(qualifier, metadata)
    end

    # Optional table or relation qualifier (e.g. `"orders"`).
    @[AlwaysInline]
    def qualifier : String?
      @extra.try(&.qualifier)
    end

    # Optional key-value field metadata dictionary.
    @[AlwaysInline]
    def metadata : Hash(String, String)?
      @extra.try(&.metadata)
    end

    # Returns `"qualifier.name"` when a qualifier is present, or `name` otherwise.
    def qualified_name : String
      if q = qualifier
        "#{q}.#{@name}"
      else
        @name
      end
    end

    # Returns a copy of this field with `qualifier` replaced.
    def with_qualifier(qualifier : String?) : Field
      Field.new(@name, @data_type, @nullable, qualifier, metadata)
    end

    # Returns a copy of this field with nullability set to `nullable`.
    def with_nullable(nullable : Bool) : Field
      Field.new(@name, @data_type, nullable, qualifier, metadata)
    end

    # Returns a copy of this field named `name`.
    def with_name(name : String) : Field
      Field.new(name, @data_type, @nullable, qualifier, metadata)
    end

    # Returns a copy of this field with `data_type` replaced.
    def with_data_type(data_type : DataType) : Field
      Field.new(@name, data_type, @nullable, qualifier, metadata)
    end

    # Returns a copy of this field with `metadata` replaced.
    def with_metadata(metadata : Hash(String, String)?) : Field
      Field.new(@name, @data_type, @nullable, qualifier, metadata)
    end

    # Returns `true` if the fields are equal and so is their metadata, including that of
    # nested child fields. Empty and absent metadata are the same.
    def equals_with_metadata?(other : Field) : Bool
      self == other &&
        Field.same_metadata?(metadata, other.metadata) &&
        @data_type.equals_with_metadata?(other.data_type)
    end

    protected def self.same_metadata?(a : Hash(String, String)?, b : Hash(String, String)?) : Bool
      a = nil if a && a.empty?
      b = nil if b && b.empty?
      a == b
    end

    # Returns `true` if `name`, `data_type`, `nullable?`, and `qualifier` all match `other`.
    @[AlwaysInline]
    def ==(other : Field) : Bool
      return false unless @nullable == other.nullable? && @data_type == other.data_type
      return false unless (@name.same?(other.name) || @name == other.name)
      e1 = @extra
      e2 = other.extra
      return true if e1.same?(e2)
      q1 = e1.try(&.qualifier)
      q2 = e2.try(&.qualifier)
      q1.same?(q2) || q1 == q2
    end

    def hash(hasher)
      hasher = @name.hash(hasher)
      hasher = @data_type.hash(hasher)
      hasher = @nullable.hash(hasher)
      hasher = qualifier.hash(hasher)
      hasher
    end

    def to_s(io : IO) : Nil
      io << qualified_name << ": " << @data_type
      io << '?' if @nullable
    end
  end

  # Immutable columnar schema with lazy, thread-safe O(1) field lookup by name.
  #
  # Implements `Indexable(Field)` for positional access and iteration.
  #
  # ```
  # schema = Arrow::Schema.new([
  #   Arrow::Field.new("id", Arrow::DataType::Int64, nullable: false),
  #   Arrow::Field.new("region", Arrow::DataType::Utf8View),
  # ])
  # schema.index_of("region")        # => 1
  # schema.project([0]).column_names # => ["id"]
  # ```
  class Schema
    include Indexable(Field)

    # Ordered array of column `Field` definitions.
    getter fields : Array(Field)
    # Optional key-value schema-level metadata dictionary.
    getter metadata : Hash(String, String)?

    @index_by_name = Atomic(Hash(String, Int32)?).new(nil)

    # Creates a new `Schema` from a copy of `fields` and optional schema `metadata`.
    def initialize(fields : Array(Field), @metadata : Hash(String, String)? = nil)
      @fields = fields.dup
    end

    protected def initialize(*, owned_fields @fields : Array(Field), @metadata : Hash(String, String)? = nil)
    end

    def size : Int32
      @fields.size
    end

    def empty? : Bool
      @fields.empty?
    end

    @[AlwaysInline]
    def unsafe_fetch(index : Int) : Field
      @fields.unsafe_fetch(index)
    end

    def [](index : Int) : Field
      fetch(index) { raise IndexOutOfBoundsError.new("Field index #{index} out of bounds for schema of size #{@fields.size}") }
    end

    # Returns the zero-based column index for `name`, or `nil` if absent.
    def index(name : String) : Int32?
      index_of?(name)
    end

    # Returns `true` if a field named `name` exists in this schema.
    def includes?(name : String) : Bool
      !index_of?(name).nil?
    end

    # Returns the `Field` named `name`, raising `SchemaError` if absent.
    def field(name : String) : Field
      idx = index_of(name)
      @fields.unsafe_fetch(idx)
    end

    # Returns the zero-based column index for `name`, or `nil` if absent.
    @[AlwaysInline]
    def index_of?(name : String) : Int32?
      index_map[name]?
    end

    # Returns the zero-based column index for `name`, raising `SchemaError` if absent.
    @[AlwaysInline]
    def index_of(name : String) : Int32
      index_map[name]? || raise_column_not_found(name)
    end

    # Returns the list of field names in schema order.
    def column_names : Array(String)
      @fields.map(&.name)
    end

    # Returns a new `Schema` containing only the fields at the given `indices`,
    # preserving schema metadata.
    def project(indices : Array(Int32)) : Schema
      n = @fields.size
      m = indices.size
      src = @fields.to_unsafe
      idx_ptr = indices.to_unsafe
      projected = Array(Field).new(m) do |k|
        i = idx_ptr[k]
        if i < 0 || i >= n
          raise IndexOutOfBoundsError.new("Projection index #{i} out of bounds for schema width #{n}")
        end
        src[i]
      end
      Schema.new(owned_fields: projected, metadata: @metadata)
    end

    # Returns `true` if `self` and `other` contain equal fields in the same order.
    def ==(other : Schema) : Bool
      return true if same?(other)
      n = @fields.size
      return false unless n == other.fields.size
      p1 = @fields.to_unsafe
      p2 = other.fields.to_unsafe
      i = 0
      while i < n
        return false unless p1[i] == p2[i]
        i &+= 1
      end
      true
    end

    # Returns `true` if the schemas are equal and so is all schema, field, and nested field metadata.
    def equals_with_metadata?(other : Schema) : Bool
      return false unless self == other
      mine = @metadata || {} of String => String
      theirs = other.metadata || {} of String => String
      mine == theirs && @fields.each_with_index.all? { |field, i| field.equals_with_metadata?(other.fields[i]) }
    end

    def hash(hasher)
      @fields.hash(hasher)
    end

    @[AlwaysInline]
    private def index_map : Hash(String, Int32)
      @index_by_name.get(:acquire) || build_index_map
    end

    @[NoInline]
    private def build_index_map : Hash(String, Int32)
      n = @fields.size
      map = Hash(String, Int32).new(initial_capacity: n)
      ptr = @fields.to_unsafe
      i = 0
      while i < n
        name = ptr[i].name
        map[name] = i unless map.has_key?(name)
        i &+= 1
      end
      @index_by_name.set(map, :release)
      map
    end

    @[NoInline]
    private def raise_column_not_found(name : String) : NoReturn
      raise SchemaError.new("Column #{name.inspect} not found in schema [#{column_names.join(", ")}]")
    end

    def to_s(io : IO) : Nil
      io << "Schema("
      @fields.each_with_index do |f, i|
        io << ", " if i > 0
        f.to_s(io)
      end
      io << ')'
    end
  end
end
