# frozen_string_literal: false
# = uri/ftp.rb
#
# Author:: Akira Yamada <akira@ruby-lang.org>
# License:: You can redistribute it and/or modify it under the same term as Ruby.
#
# See URI for general documentation
#

require_relative 'generic'

module URI

  #
  # FTP URI syntax is defined by RFC1738 section 3.2.
  #
  # This class will be redesigned because of difference of implementations;
  # the structure of its path. draft-hoffman-ftp-uri-04 is a draft but it
  # is a good summary about the de facto spec.
  # https://datatracker.ietf.org/doc/html/draft-hoffman-ftp-uri-04
  #
  class FTP < Generic
    # A Default port of 21 for URI::FTP.
    DEFAULT_PORT = 21

    #
    # An Array of the available components for URI::FTP.
    #
    COMPONENT = [
      :scheme,
      :userinfo, :host, :port,
      :path, :typecode
    ].freeze

    #
    # Typecode is "a", "i", or "d".
    #
    # * "a" indicates a text file (the FTP command was ASCII)
    # * "i" indicates a binary file (FTP command IMAGE)
    # * "d" indicates the contents of a directory should be displayed
    #
    TYPECODE = ['a', 'i', 'd'].freeze

    # Typecode prefix ";type=".
    TYPECODE_PREFIX = ';type='.freeze

    # The typecodes at the end of a path.
    TYPECODE_SUFFIXES = TYPECODE.map { |typecode| "#{TYPECODE_PREFIX}#{typecode}".freeze }.freeze # :nodoc:
    private_constant :TYPECODE_SUFFIXES

    def self.new2(user, password, host, port, path,
                  typecode = nil, arg_check = true) # :nodoc:
      # Do not use this method!  Not tested.  [Bug #7301]
      # This methods remains just for compatibility,
      # Keep it undocumented until the active maintainer is assigned.
      typecode = nil if typecode.size == 0
      if typecode && !TYPECODE.include?(typecode)
        raise ArgumentError,
          "bad typecode is specified: #{typecode}"
      end

      # do escape

      self.new('ftp',
               [user, password],
               host, port, nil,
               typecode ? path + TYPECODE_PREFIX + typecode : path,
               nil, nil, nil, arg_check)
    end

    #
    # Creates a new URI::FTP object from components, with syntax checking.
    #
    # The components accepted are +userinfo+, +host+, +port+, +path+, and
    # +typecode+.
    #
    # The components should be provided either as an Array, or as a Hash
    # with keys formed by preceding the component names with a colon.
    #
    # If an Array is used, the components must be passed in the
    # order <code>[userinfo, host, port, path, typecode]</code>.
    #
    # If the path supplied is absolute, it will be escaped in order to
    # make it absolute in the URI.
    #
    # Examples:
    #
    #     require 'uri'
    #
    #     uri1 = URI::FTP.build(['user:password', 'ftp.example.com', nil,
    #       '/path/file.zip', 'i'])
    #     uri1.to_s  # => "ftp://user:password@ftp.example.com/%2Fpath/file.zip;type=i"
    #
    #     uri2 = URI::FTP.build({:host => 'ftp.example.com',
    #       :path => 'ruby/src'})
    #     uri2.to_s  # => "ftp://ftp.example.com/ruby/src"
    #
    def self.build(args)

      # Fix the incoming path to be generic URL syntax
      # FTP path  ->  URL path
      # foo/bar       /foo/bar
      # /foo/bar      /%2Ffoo/bar
      #
      if args.kind_of?(Array)
        args[3] = '/' + args[3].sub(/^\//, '%2F')
      else
        args[:path] = '/' + args[:path].sub(/^\//, '%2F')
      end

      tmp = Util::make_components_hash(self, args)

      if tmp[:typecode]
        if tmp[:typecode].size == 1
          tmp[:typecode] = TYPECODE_PREFIX + tmp[:typecode]
        end
        tmp[:path] << tmp[:typecode]
      end

      return super(tmp)
    end

    #
    # Creates a new URI::FTP object from generic URL components with no
    # syntax checking.
    #
    # Unlike build(), this method does not escape the path component as
    # required by RFC1738; instead it is treated as per RFC2396.
    #
    # Arguments are +scheme+, +userinfo+, +host+, +port+, +registry+, +path+,
    # +opaque+, +query+, and +fragment+, in that order.
    #
    def initialize(scheme,
                   userinfo, host, port, registry,
                   path, opaque,
                   query,
                   fragment,
                   parser = nil,
                   arg_check = false)
      raise InvalidURIError unless path
      path = path.sub(/^\//,'')
      path.sub!(/^%2F/,'/')
      # The typecode of a URL is read from its path, so it is checked
      # before it becomes one.
      if arg_check && (tmp = path.index(TYPECODE_PREFIX))
        check_typecode(path[tmp + TYPECODE_PREFIX.size..-1])
      end
      @typecode = nil
      super(scheme, userinfo, host, port, registry, path, opaque,
            query, fragment, parser, arg_check)
      # A URL has its typecode read by #replace_url_components.
      return if whatwg_url?
      if tmp = @path.index(TYPECODE_PREFIX)
        typecode = @path[tmp + TYPECODE_PREFIX.size..-1]
        @path = @path[0..tmp - 1]

        if arg_check
          self.typecode = typecode
        else
          self.set_typecode(typecode)
        end
      end
    end

    # typecode accessor.
    #
    # See URI::FTP::COMPONENT.
    #
    # The typecode of a URL is frozen, as its other components are,
    # which one loaded by Marshal is not.
    def typecode
      @typecode.freeze if whatwg_url?
      @typecode
    end

    # Validates typecode +v+,
    # returns +true+ or +false+.
    #
    def check_typecode(v)
      if TYPECODE.include?(v)
        return true
      else
        raise InvalidComponentError,
          "bad typecode(expected #{TYPECODE.join(', ')}): #{v}"
      end
    end
    private :check_typecode

    # Private setter for the typecode +v+.
    #
    # See also URI::FTP.typecode=.
    #
    def set_typecode(v)
      @typecode = whatwg_url? && v ? v.dup.freeze : v
    end
    protected :set_typecode

    #
    # Args:
    #
    # +v+::
    #    String
    #
    # Description:
    #
    # Public setter for the typecode +v+
    # (with validation).
    #
    # See also URI::FTP.check_typecode.
    #
    # Usage:
    #
    #   require 'uri'
    #
    #   uri = URI.parse("ftp://john@ftp.example.com/my_file.img")
    #   #=> #<URI::FTP ftp://john@ftp.example.com/my_file.img>
    #   uri.typecode = "i"
    #   uri
    #   #=> #<URI::FTP ftp://john@ftp.example.com/my_file.img;type=i>
    #
    def typecode=(typecode)
      check_typecode(typecode)
      set_typecode(typecode)
      typecode
    end

    def merge(oth) # :nodoc:
      # A URL reads the typecode of the result from its path.
      return super if whatwg_url?
      tmp = super(oth)
      if self != tmp
        tmp.set_typecode(oth.typecode)
      end

      return tmp
    end

    # Returns the path from an FTP URI.
    #
    # RFC 1738 specifically states that the path for an FTP URI does not
    # include the / which separates the URI path from the URI host. Example:
    #
    # <code>ftp://ftp.example.com/pub/ruby</code>
    #
    # The above URI indicates that the client should connect to
    # ftp.example.com then cd to pub/ruby from the initial login directory.
    #
    # If you want to cd to an absolute directory, you must include an
    # escaped / (%2F) in the path. Example:
    #
    # <code>ftp://ftp.example.com/%2Fpub/ruby</code>
    #
    # This method will then return "/pub/ruby".
    #
    # The path of a URL is frozen, as its other components are.
    def path
      path = @path.sub(/^\//,'').sub(/^%2F/,'/')
      whatwg_url? ? path.freeze : path
    end

    # Sets the path, which is from the login directory as #path returns
    # it. The typecode is kept.
    def path=(v) # :nodoc:
      return super unless whatwg_url?
      super("/" + v.sub(/^\//, "%2F"))
    end

    # The typecode is read from the path that the setter of the URL
    # Standard gives.
    def quick_set_path(_) # :nodoc:
      nil
    end
    private :quick_set_path

    # Private setter for the path of the URI::FTP.
    def set_path(v)
      super("/" + v.sub(/^\//, "%2F"))
    end
    protected :set_path

    protected

    # The path of the URL record, with the typecode.
    def url_path # :nodoc:
      @typecode ? "#{@path}#{TYPECODE_PREFIX}#{@typecode}" : @path
    end

    private

    # The typecode of a URL is the end of its path. The typecode is kept
    # for a path without one, which a setter of the URL Standard gives
    # for #path=.
    def replace_url_components(components, input = nil) # :nodoc:
      # WHATWG_Parser#build allocates a URI without #initialize.
      @typecode = nil unless defined?(@typecode)
      super
      if @path.end_with?(*TYPECODE_SUFFIXES)
        @typecode = @path[-1].freeze
        @path = @path[0, @path.size - TYPECODE_SUFFIXES[0].size].freeze
      end
    end

    def replace!(oth) # :nodoc:
      return super unless whatwg_url?
      return super.tap { @typecode = oth.typecode } if oth.is_a?(FTP)

      # A URL of another class, of the same scheme after #scheme=, has
      # its typecode, if any, at the end of its path, which is read from
      # there. The typecode is kept when the URL is rejected.
      typecode = @typecode
      @typecode = nil
      begin
        super
      rescue ArgumentError
        @typecode = typecode
        raise
      end
    end

    public

    # Returns a String representation of the URI::FTP.
    #
    # The typecode is written after the path, before the query and the
    # fragment, without changing the path, so that the URI can be read
    # by other threads and frozen.
    def to_s
      str = super
      return str unless @typecode && !@opaque

      tail = 0
      tail += @query.size + 1 if @query
      tail += @fragment.size + 1 if @fragment
      str.insert(str.size - tail, TYPECODE_PREFIX + @typecode)
    end
    alias to_str to_s
  end

  register_scheme 'FTP', FTP
end
