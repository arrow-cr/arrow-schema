require "./data_type"

module Arrow
  # A single column definition in a `Schema`.
  # Carries an optional `qualifier` (e.g., table or alias name) so the same
  # schema type serves both raw columnar batches and multi-table SQL plans.
  struct Field
    getter name : String
    getter data_type : DataType
    getter? nullable : Bool
    getter qualifier : String?
    getter metadata : Hash(String, String)?

    def initialize(
      @name : String,
      @data_type : DataType,
      @nullable : Bool = true,
      @qualifier : String? = nil,
      @metadata : Hash(String, String)? = nil,
    )
    end

    def qualified_name : String
      if q = @qualifier
        "#{q}.#{@name}"
      else
        @name
      end
    end

    def with_qualifier(qualifier : String?) : Field
      Field.new(@name, @data_type, @nullable, qualifier, @metadata)
    end

    def with_nullable(nullable : Bool) : Field
      Field.new(@name, @data_type, nullable, @qualifier, @metadata)
    end

    def ==(other : Field) : Bool
      @name == other.name &&
        @data_type == other.data_type &&
        @nullable == other.nullable? &&
        @qualifier == other.qualifier
    end

    def hash(hasher)
      hasher = @name.hash(hasher)
      hasher = @data_type.hash(hasher)
      hasher = @nullable.hash(hasher)
      hasher = @qualifier.hash(hasher)
      hasher
    end

    def to_s(io : IO) : Nil
      io << qualified_name << ": " << @data_type
      io << '?' if @nullable
    end
  end

  # Immutable columnar schema with O(1) field lookup by name.
  class Schema
    include Indexable(Field)

    getter fields : Array(Field)
    getter metadata : Hash(String, String)?

    @index_by_name : Hash(String, Int32)

    def initialize(fields : Array(Field), @metadata : Hash(String, String)? = nil)
      @fields = fields.dup
      @index_by_name = Hash(String, Int32).new(initial_capacity: @fields.size)
      @fields.each_with_index do |field, idx|
        @index_by_name[field.name] ||= idx
      end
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

    def index(name : String) : Int32?
      index_of?(name)
    end

    def includes?(name : String) : Bool
      !index_of?(name).nil?
    end

    def field(name : String) : Field
      idx = index_of(name)
      @fields[idx]
    end

    def index_of?(name : String) : Int32?
      @index_by_name[name]?
    end

    def index_of(name : String) : Int32
      @index_by_name[name]? || raise SchemaError.new("Column #{name.inspect} not found in schema [#{column_names.join(", ")}]")
    end

    def column_names : Array(String)
      @fields.map(&.name)
    end

    def project(indices : Array(Int32)) : Schema
      projected = indices.map do |i|
        if i < 0 || i >= @fields.size
          raise IndexOutOfBoundsError.new("Projection index #{i} out of bounds for schema width #{@fields.size}")
        end
        @fields[i]
      end
      Schema.new(projected, @metadata)
    end

    def ==(other : Schema) : Bool
      @fields == other.fields
    end

    def hash(hasher)
      @fields.hash(hasher)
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
