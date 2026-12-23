require "./data_type"

module Arrow
  # A single column definition in a `Schema`.
  # Carries an optional `qualifier` (e.g., table or alias name) so the same
  # schema type serves both raw columnar batches and multi-table SQL plans.
  struct Field
    class Extra
      getter qualifier : String?
      getter metadata : Hash(String, String)?

      def initialize(@qualifier : String? = nil, @metadata : Hash(String, String)? = nil)
      end
    end

    getter name : String
    getter data_type : DataType
    getter? nullable : Bool

    protected getter extra : Extra?

    def initialize(
      @name : String,
      @data_type : DataType,
      @nullable : Bool = true,
      qualifier : String? = nil,
      metadata : Hash(String, String)? = nil,
    )
      @extra = (qualifier.nil? && metadata.nil?) ? nil : Extra.new(qualifier, metadata)
    end

    @[AlwaysInline]
    def qualifier : String?
      @extra.try(&.qualifier)
    end

    @[AlwaysInline]
    def metadata : Hash(String, String)?
      @extra.try(&.metadata)
    end

    def qualified_name : String
      if q = qualifier
        "#{q}.#{@name}"
      else
        @name
      end
    end

    def with_qualifier(qualifier : String?) : Field
      Field.new(@name, @data_type, @nullable, qualifier, metadata)
    end

    def with_nullable(nullable : Bool) : Field
      Field.new(@name, @data_type, nullable, qualifier, metadata)
    end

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
  class Schema
    include Indexable(Field)

    getter fields : Array(Field)
    getter metadata : Hash(String, String)?

    @index_by_name = Atomic(Hash(String, Int32)?).new(nil)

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

    def index(name : String) : Int32?
      index_of?(name)
    end

    def includes?(name : String) : Bool
      !index_of?(name).nil?
    end

    def field(name : String) : Field
      idx = index_of(name)
      @fields.unsafe_fetch(idx)
    end

    @[AlwaysInline]
    def index_of?(name : String) : Int32?
      index_map[name]?
    end

    @[AlwaysInline]
    def index_of(name : String) : Int32
      index_map[name]? || raise_column_not_found(name)
    end

    def column_names : Array(String)
      @fields.map(&.name)
    end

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
