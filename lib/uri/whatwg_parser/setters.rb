# frozen_string_literal: true
module URI
  class WHATWG_Parser
    # The setters of the URL Standard (https://url.spec.whatwg.org/#api)
    # on a URL record. Each returns false when the URL Standard leaves the
    # URL unchanged because the value is rejected, and true otherwise,
    # including when only a part of the value is applied.

    private

    # The protocol setter: the scheme state with a state override.
    def set_url_scheme(url, value)
      match = SCHEME.match(remove_tab_and_newline(value) + ":")
      return false unless match

      scheme = match[0].chop.downcase
      return false if special?(url.scheme) != special?(scheme)
      return false if scheme == "file" && (includes_credentials?(url) || url.port)
      return false if url.scheme == "file" && url.host == ""

      url.scheme = scheme
      url.port = nil if url.port == SPECIAL_SCHEMES[scheme]
      true
    end

    # The username setter. The value is not stripped of tabs and newlines.
    def set_url_username(url, value)
      return false if cannot_have_credentials_or_port?(url)
      url.username = utf8_percent_encode(value, USERINFO_PERCENT_ENCODE_SET)
      true
    end

    # The password setter.
    def set_url_password(url, value)
      return false if cannot_have_credentials_or_port?(url)
      url.password = utf8_percent_encode(value, USERINFO_PERCENT_ENCODE_SET)
      true
    end

    # The username and password setters together, for a userinfo that
    # the basic URL parser would split at its first ":".
    # Both reject the same URLs, so either both are applied or neither.
    def set_url_userinfo(url, username, password)
      set_url_username(url, username) && set_url_password(url, password)
    end

    # Replaces the opaque path and the query of +url+, which has an opaque
    # path, by those of the scheme, ":" and +value+ parsed with the
    # fragment of +url+, as the href setter would. +value+ with "#", or
    # one that does not give an opaque path, is rejected.
    def set_url_opaque(url, value)
      return false unless url.path.is_a?(String)
      value = value.to_s
      return false if value.include?("#")

      input = url.fragment ? "#{url.scheme}:#{value}##{url.fragment}" : "#{url.scheme}:#{value}"
      parsed = begin
        basic_parse(input)
      rescue InvalidURIError
        return false
      end
      return false unless parsed.path.is_a?(String) && parsed.scheme == url.scheme

      url.path = parsed.path
      url.query = parsed.query
      url.fragment = parsed.fragment
      true
    end

    # Removes the username and the password, as URI::Generic does when
    # the host or the port changes (CVE-2025-27221). The URL Standard
    # keeps them. Returns true.
    def clear_url_credentials(url)
      url.username = ""
      url.password = ""
      true
    end

    # The hostname setter: the hostname state with a state override, or
    # the file host state for a file URL.
    def set_url_hostname(url, value)
      return false if url.path.is_a?(String)

      input = remove_tab_and_newline(value)
      return set_url_file_host(url, input) if url.scheme == "file"

      special = special?(url.scheme)
      authority_end = input.index(special ? SPECIAL_AUTHORITY_END : AUTHORITY_END) || input.size
      buffer, port = split_host_and_port(input[0, authority_end])
      # A ":" outside brackets starts the port, which the hostname setter
      # does not set.
      return false if port
      return false if special && buffer.empty?
      return false if buffer.empty? && (includes_credentials?(url) || url.port)

      host = try_parse_host(buffer, special)
      return false unless host
      url.host = host
      true
    end

    # The file host state with a state override.
    def set_url_file_host(url, input)
      url.host = file_host(input[0, input.index(SPECIAL_AUTHORITY_END) || input.size])
      true
    rescue InvalidURIError
      false
    end

    def try_parse_host(buffer, special)
      parse_host(buffer, special)
    rescue InvalidURIError
      nil
    end

    # The port setter: the port state with a state override, which takes
    # the leading digits.
    def set_url_port(url, value)
      return false if cannot_have_credentials_or_port?(url)

      # Only the empty string removes the port, before tabs and newlines
      # are removed.
      if value.to_s.empty?
        url.port = nil
        return true
      end

      digits = remove_tab_and_newline(value)[/\A[0-9]*/]
      return false if digits.empty?
      port = port_number(digits)
      return false if port > MAX_PORT
      url.port = port == SPECIAL_SCHEMES[url.scheme] ? nil : port
      true
    end

    # The pathname setter: the path start state with a state override,
    # in which "?" and "#" are part of the path.
    def set_url_path(url, value)
      return false if url.path.is_a?(String)

      input = remove_tab_and_newline(value)
      special = special?(url.scheme)
      url.path =
        if input.empty? && !special
          url.host.nil? ? [""] : []
        else
          parse_path(input, special, [], file: url.scheme == "file")
        end
      true
    end

    # The search setter, given the query without a leading "?", or nil
    # to remove it.
    def set_url_query(url, value)
      if value.nil?
        url.query = nil
      else
        encode_set = special?(url.scheme) ? SPECIAL_QUERY_PERCENT_ENCODE_SET : QUERY_PERCENT_ENCODE_SET
        url.query = utf8_percent_encode(remove_tab_and_newline(value), encode_set)
      end
      true
    end

    # The hash setter, given the fragment without a leading "#", or nil
    # to remove it.
    def set_url_fragment(url, value)
      if value.nil?
        url.fragment = nil
      else
        url.fragment = utf8_percent_encode(remove_tab_and_newline(value), FRAGMENT_PERCENT_ENCODE_SET)
      end
      true
    end

    def remove_tab_and_newline(value)
      value.to_s.delete(ASCII_TAB_OR_NEWLINE)
    end

    def special?(scheme)
      SPECIAL_SCHEMES.key?(scheme)
    end

    def includes_credentials?(url)
      !url.username.empty? || !url.password.empty?
    end

    def cannot_have_credentials_or_port?(url)
      url.host.nil? || url.host == "" || url.scheme == "file"
    end

    # Makes a URI built by WHATWG_Parser follow the URL Standard in its
    # setters, equality, normalization, merge and routes. Prepended to
    # URI::Generic; a URI that WHATWG_Parser did not build, or one that is
    # still being initialized, keeps the methods of URI::Generic.
    #
    # A value that the URL Standard ignores leaves the URI unchanged, as in
    # the URL Standard. A value that is not a string of Unicode raises
    # InvalidComponentError. As URI::Generic does (CVE-2025-27221),
    # #host=, #hostname= and #port= clear the credentials, and #user=
    # clears the password, unlike the URL Standard.
    #
    # The setters check whether this is a URL of DEFAULT_PARSER before
    # #whatwg_url?, and set a common value without the URL record, to be
    # as quick as those of URI::Generic. A URI without a parser, as one of
    # URI::RFC3986_PARSER is, is told without calling #whatwg_url?.
    module URLMethods # :nodoc:
      def scheme=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        scheme = @scheme
        unless quick_set_scheme(v)
          update_whatwg_url(:scheme, v) { |parser, url, value| parser.__send__(:set_url_scheme, url, value) }
        end
        # As in #scheme_changed, without the call.
        @scheme_class_unknown = true if scheme != @scheme && @parser == false
        v
      end

      def user=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return v if quick_set_user(v)
        update_whatwg_url(:user, v) do |parser, url, value|
          parser.__send__(:set_url_userinfo, url, value.to_s, "")
        end
      end

      def password=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        # A URL with a password can have credentials, and its username is
        # removed with the password if it is empty, as #to_components
        # writes no ":" for no password.
        if v.nil? && @password
          @user = nil if @user.empty?
          return @password = nil
        end
        return v if quick_set_password(v)
        update_whatwg_url(:password, v) { |parser, url, value| parser.__send__(:set_url_password, url, value.to_s) }
      end

      # Sets the username and the password from "user:password", split at
      # the first ":", or from [user, password]. Empty or nil credentials
      # are removed.
      def userinfo=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return v if quick_set_userinfo(v)
        update_whatwg_url(:userinfo, v) do |parser, url, value|
          username, password = value.is_a?(Array) ? value : value.to_s.split(":", 2)
          parser.__send__(:set_url_userinfo, url, username.to_s, password.to_s)
        end
      end

      def host=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return v if quick_set_host(v)
        update_whatwg_url(:host, v) do |parser, url, value|
          parser.__send__(:set_url_hostname, url, value) && parser.__send__(:clear_url_credentials, url)
        end
      end

      # A value that is not a String of an ASCII-compatible encoding, which
      # URI::Generic#hostname= reads, is converted as for #host= before it
      # puts an IPv6 address in brackets. The value given is returned, as
      # by the other setters.
      def hostname=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return super if v.nil? || (v.is_a?(String) && v.encoding.ascii_compatible?)
        super(utf8_value(parser, :host, v))
        v
      end

      def port=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return v if quick_set_port(v)
        update_whatwg_url(:port, v) do |parser, url, value|
          parser.__send__(:set_url_port, url, value) && parser.__send__(:clear_url_credentials, url)
        end
      end

      def path=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return v if quick_set_path(v)
        update_whatwg_url(:path, v) { |parser, url, value| parser.__send__(:set_url_path, url, value) }
      end

      # The URL Standard has no setter for an opaque path, which only the
      # href setter changes: the value, which includes the query as
      # #opaque does, is parsed as by the href setter. A URL without an
      # opaque path, such as one with a host, cannot get one. Unlike the
      # setters of the URL Standard, a value rejected raises
      # InvalidComponentError, as the href setter throws.
      def opaque=(v)
        return super if @parser.nil? || !whatwg_url?
        update_whatwg_url(:opaque, v) do |parser, url, value|
          parser.__send__(:set_url_opaque, url, value) or
            raise InvalidComponentError, "bad component(expected opaque component): #{v}"
        end
      end

      def query=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        # An opaque path has the query.
        return @query = nil if v.nil? && !@opaque
        return v if quick_set_query(v)
        update_whatwg_url(:query, v) { |parser, url, value| parser.__send__(:set_url_query, url, value) }
      end

      def fragment=(v)
        return super unless @parser == false || (!@parser.nil? && whatwg_url?)
        return @fragment = nil if v.nil?
        return v if quick_set_fragment(v)
        update_whatwg_url(:fragment, v) { |parser, url, value| parser.__send__(:set_url_fragment, url, value) }
      end

      # The default port of the scheme, which can change with #scheme=
      # while the class stays.
      def default_port
        return super if @parser.nil? || !whatwg_url?
        SPECIAL_SCHEMES[@scheme]
      end

      # Two URIs built by WHATWG_Parser are equal when their
      # serializations are (URL equivalence), whatever their classes. One
      # built by WHATWG_Parser is not equal to one that is not.
      def ==(oth)
        oth_whatwg_url = oth.is_a?(Generic) && oth.whatwg_url?
        return super unless whatwg_url? || oth_whatwg_url
        whatwg_url? && oth_whatwg_url && to_s == oth.to_s
      end

      # As ==, two URIs built by WHATWG_Parser are eql? when their
      # serializations are, and, as for any URI, their classes. The
      # components of a class, which URI::Generic#eql? compares, may leave
      # out a part of a URL, such as the query of a URI::File.
      def eql?(oth)
        oth_whatwg_url = oth.is_a?(Generic) && oth.whatwg_url?
        return super unless whatwg_url? || oth_whatwg_url
        whatwg_url? && oth_whatwg_url && self.class == oth.class && to_s == oth.to_s
      end

      def hash
        return super if @parser.nil? || !whatwg_url?
        to_s.hash
      end

      # The URL serializer, which writes the components of a URL as they
      # are, as Generic#to_s does, but "//" only for a URL with a host,
      # while Generic#to_s writes it for any file or postgres URI. (A file
      # URL always has a host.)
      def to_s
        return super if @parser.nil? || !whatwg_url?

        # A String in UTF-8, the encoding of this file, which is not frozen
        # with any Ruby. (String.new with keywords takes longer.)
        str = ''.dup
        str << @scheme
        str << ":"
        if @opaque
          str << @opaque
        else
          if @host
            str << "//"
            if @user
              str << @user
              if @password
                str << ":"
                str << @password
              end
              str << "@"
            end
            str << @host
            if @port && @port != SPECIAL_SCHEMES[@scheme]
              str << ":"
              str << @port.to_s
            end
          end
          str << @path
          if @query
            str << "?"
            str << @query
          end
        end
        if @fragment
          str << "#"
          str << @fragment
        end
        str
      end
      alias to_str to_s

      # The URL Standard resolves a reference while parsing it against a
      # base, so WHATWG_Parser does the whole merge.
      #
      # A string merged into a relative URI, which is not a URL, is parsed
      # by URI.parser, as URI.join parses it.
      #
      # A URL of DEFAULT_PARSER and of the class of its scheme is parsed
      # from its string into the same URL against any base, so it is
      # given back, as an absolute URI is by the merge of RFC 3986.
      def merge(oth)
        kept = @parser if defined?(@parser)
        if kept == false
          return oth if Generic === oth && oth.url_of_scheme_class?
          return DEFAULT_PARSER.__send__(:merge, self, oth)
        end
        parser = self.parser
        return parser.__send__(:merge, self, oth) if parser.is_a?(WHATWG_Parser)
        return super if absolute? || oth.is_a?(Generic)
        super(PARSER.__send__(:convert_to_uri, oth))
      end
      alias + merge

      # As #route_from of +oth+ from this URL. +oth+ is converted to a URL,
      # as an absolute URI is, so its #route_from would find the route by
      # WHATWG_Parser too.
      def route_to(oth)
        parser = self.parser
        return super unless parser.is_a?(WHATWG_Parser)
        parser.__send__(:route, self, parser.__send__(:convert_to_uri, route_uri(oth)))
      end

      # The shortest reference that resolves to this URL against +oth+ by
      # the URL Standard, as WHATWG_Parser finds it.
      #
      # A URL, which has a scheme, is never relative.
      def route_from(oth)
        parser = self.parser
        return super unless parser.is_a?(WHATWG_Parser)
        parser.__send__(:route, parser.__send__(:convert_to_uri, route_uri(oth)), self)
      end
      alias - route_from

      # A URL is already normalized by the URL Standard, which the
      # normalization of RFC 3986 would make another URL of.
      def normalize!
        return super if @parser.nil? || !whatwg_url?
        nil
      end

      # A URL changes only through its setters, as in the URL Standard,
      # whose getters return strings that cannot be changed, so the
      # components of a URL are frozen. Changing one in place would skip
      # the setter, and its percent-encoding and validation. A component
      # that is not frozen, as of a URL loaded by Marshal, is frozen by
      # its getter. The getters read the variables as those of
      # URI::Generic do. (A method defined by define_method could not be
      # called in a non-main Ractor.)
      def scheme
        value = @scheme
        value.nil? || value.frozen? ? value : frozen_variable(:@scheme, value)
      end

      def user
        value = @user
        value.nil? || value.frozen? ? value : frozen_variable(:@user, value)
      end

      def password
        value = @password
        value.nil? || value.frozen? ? value : frozen_variable(:@password, value)
      end

      def host
        value = @host
        value.nil? || value.frozen? ? value : frozen_variable(:@host, value)
      end

      def path
        value = @path
        value.nil? || value.frozen? ? value : frozen_variable(:@path, value)
      end

      def opaque
        value = @opaque
        value.nil? || value.frozen? ? value : frozen_variable(:@opaque, value)
      end

      def query
        value = @query
        value.nil? || value.frozen? ? value : frozen_variable(:@query, value)
      end

      def fragment
        value = @fragment
        value.nil? || value.frozen? ? value : frozen_variable(:@fragment, value)
      end

      protected

      # The path of the URL record, which URI::FTP writes with its
      # typecode.
      def url_path
        @path
      end

      # A URL keeps false for DEFAULT_PARSER, which is quicker to check
      # and is not copied by Marshal as a parser would be, or another
      # WHATWG_Parser. A version of uri with URI::RFC3986_PARSER as the
      # default parser reads false as no parser, so a URL that it loads
      # with Marshal is a URI of RFC 3986 there. No other URI keeps one, as
      # URI::Generic.new keeps none while a URI is being built.
      def whatwg_url?
        return false unless defined?(@parser)
        parser = @parser
        parser == false || parser.is_a?(WHATWG_Parser)
      end

      # Whether this is a URL of DEFAULT_PARSER and of the class of its
      # scheme, which its string is parsed into.
      #
      # A URL of DEFAULT_PARSER that is not known to be of the class that
      # the parser makes for its scheme keeps true in @scheme_class_unknown,
      # as #scheme= keeps the class and URI::Generic.new makes a URL of its
      # own class. WHATWG_Parser checks the class of one when it is merged.
      # A parsed URL is known to be of the class, and has no such instance
      # variable, as each one makes a copy of a URI slower.
      def url_of_scheme_class?
        return false unless defined?(@parser) && @parser == false
        !(defined?(@scheme_class_unknown) && @scheme_class_unknown)
      end

      # Marks a URI that +parser+ has finished building, which
      # +of_scheme_class+ says is of the class of its scheme.
      def whatwg_url!(parser, of_scheme_class = false)
        if parser.equal?(DEFAULT_PARSER)
          @parser = false
          if !of_scheme_class
            @scheme_class_unknown = true
          elsif defined?(@scheme_class_unknown)
            @scheme_class_unknown = nil
          end
        else
          @parser = parser
          @scheme_class_unknown = nil if defined?(@scheme_class_unknown)
        end
      end

      # Marks a URL of DEFAULT_PARSER that WHATWG_Parser has found to be of
      # the class of its scheme, unless it is frozen.
      def of_scheme_class!
        @scheme_class_unknown = nil if defined?(@scheme_class_unknown) && @parser == false && !frozen?
      end

      # Leaves a URI that WHATWG_Parser does not make a URL without a
      # parser, which is URI::RFC3986_PARSER for a URI that is not a URL.
      def unbind_parser
        @parser = nil
        @scheme_class_unknown = nil if defined?(@scheme_class_unknown)
      end

      private

      COMPONENT_VARIABLES = %i[@scheme @user @password @host @port @path @query @opaque @fragment].freeze

      # A URL of DEFAULT_PARSER whose scheme was +scheme+ may be of another
      # class than that of its new scheme, which WHATWG_Parser checks when
      # it is merged.
      def scheme_changed(scheme)
        @scheme_class_unknown = true if scheme != @scheme && @parser == false
      end
      private_constant :COMPONENT_VARIABLES

      # Generic#merge! replaces the components through the setters, which
      # for a URL would apply the setters of the URL Standard to values
      # that are already serialized, and would also set the registry,
      # which always fails. The components are copied as they are.
      #
      # #scheme= keeps the class while #merge returns a URI of the class
      # of the scheme, so a URL of the same scheme is taken whatever its
      # class, through its URL record. Another scheme is rejected as with
      # URI::RFC3986_PARSER.
      def replace!(oth)
        return super if @parser.nil? || !whatwg_url?

        if self.class == oth.class
          scheme = @scheme
          COMPONENT_VARIABLES.each do |name|
            instance_variable_set(name, oth.instance_variable_get(name))
          end
          scheme_changed(scheme)
        elsif oth.is_a?(Generic) && oth.whatwg_url? && oth.scheme == @scheme
          parser = self.parser
          replace_url_components(parser.__send__(:to_components, parser.__send__(:url_record, oth)))
        else
          raise ArgumentError, "expected #{self.class} object"
        end
      end

      # Converts +oth+ to a URI for a route. WHATWG_Parser builds absolute
      # URIs only, so a relative reference is rejected here as
      # Generic#route_from rejects a relative URI.
      def route_uri(oth)
        parser.__send__(:absolute_uri, oth) or raise BadURIError, "relative URI: #{oth}"
      end

      # The quick setters set a component of a URL without its URL record,
      # for a string of the ASCII characters that the setter of the URL
      # Standard would take as they are. Each returns true if it is set,
      # or false or nil to leave it to #update_whatwg_url.

      # nil is set by #fragment=.
      def quick_set_fragment(value)
        fragment = quick_value(value, QUICK_BUILD_FRAGMENT) or return
        @fragment = fragment
        true
      end

      # Between two special schemes or two schemes that are not special,
      # but file. The port of the new scheme by default is removed.
      def quick_set_scheme(value)
        return unless quick_ascii?(value, QUICK_BUILD_SCHEME)
        scheme = quick_utf8(value.downcase)
        default = SPECIAL_SCHEMES[scheme]
        old_default = SPECIAL_SCHEMES[@scheme]
        return if scheme == "file" || @scheme == "file" || default.nil? != old_default.nil?

        @port = default if @port == old_default
        @scheme = scheme
        true
      end

      # A URL without a host, or with an opaque path, has no authority or
      # path to set, and those of a file URL are read in their own ways.
      def quick_authority?
        @host && !@opaque && @scheme != "file"
      end

      # Not in an opaque path, which has the query. nil is set by
      # #query=.
      def quick_set_query(value)
        return if @opaque
        query = quick_value(value, QUICK_BUILD_QUERY) or return
        @query = query
        true
      end

      def quick_set_path(value)
        return unless quick_authority?
        path = quick_value(value, QUICK_SET_PATH) or return
        @path = path
        true
      end

      # With the credentials removed. The host of a special URL is read as
      # the basic URL parser reads it quickly, and that of another URL is
      # opaque.
      def quick_set_host(value)
        return unless quick_authority? && value.instance_of?(String) && value.ascii_only? && !value.empty?

        # The domains and IPv4 addresses that each pattern matches are
        # those of QUICK_SET_HOST.
        ends_in_number = QUICK_NUMBER_LAST_BYTES[value.getbyte(-1) | 0x20]
        if !SPECIAL_SCHEMES.key?(@scheme)
          return unless value.match?(QUICK_SET_HOST)
          host = quick_copy(value)
        elsif ends_in_number && value.match?(QUICK_SET_IPV4)
          host = quick_copy(value)
        elsif !ends_in_number && value.match?(QUICK_SET_DOMAIN)
          # The domain in lowercase.
          host = quick_utf8(value.downcase)
        elsif value.match?(QUICK_SET_HOST)
          # A new string.
          host = WHATWG_PARSER.__send__(:quick_special_host, value) or return
          host = quick_utf8(host)
        else
          return
        end
        @host = host
        @user = @password = nil
        true
      end

      # A URL with an empty host has no credentials or port.
      def quick_credentials?
        @host && !@host.empty? && !@opaque && @scheme != "file"
      end

      # With the credentials removed. The empty string and nil remove the
      # port.
      def quick_set_port(value)
        return unless quick_credentials?
        if value.nil?
          @port = SPECIAL_SCHEMES[@scheme]
        elsif value.is_a?(Integer)
          return unless value >= 0 && value <= MAX_PORT
          @port = value
        else
          return unless quick_ascii?(value, QUICK_SET_PORT)
          if value.empty?
            @port = SPECIAL_SCHEMES[@scheme]
          else
            port = value.to_i
            return if port > MAX_PORT
            @port = port
          end
        end
        @user = @password = nil
        true
      end

      def quick_set_user(value)
        return unless quick_credentials?
        username = value.nil? ? "" : quick_value(value, QUICK_SET_CREDENTIAL) or return
        @user = username.empty? ? nil : username
        @password = nil
        true
      end

      def quick_set_password(value)
        return unless quick_credentials?
        if value.nil?
          # As #quick_set_credentials does for no password.
          @user = nil if @user && @user.empty?
          @password = nil
          return true
        end
        password = quick_value(value, QUICK_SET_CREDENTIAL) or return
        quick_set_credentials(@user || "", password)
      end

      # Split at the first ":", as by #userinfo=.
      def quick_set_userinfo(value)
        return unless quick_credentials?
        if value.nil?
          @user = @password = nil
          return true
        end
        userinfo = quick_value(value, QUICK_SET_USERINFO) or return
        # String#split gives no username for the empty string.
        username, password = userinfo.split(":", 2)
        quick_set_credentials((username || "").freeze, (password || "").freeze)
      end

      # Sets the credentials, as #to_components gives them.
      def quick_set_credentials(username, password)
        if password.empty?
          @user = username.empty? ? nil : username
          @password = nil
        else
          @user = username
          @password = password
        end
        true
      end

      # +value+ in UTF-8 and frozen, not to be changed by the caller, if
      # it is a String of ASCII characters that match +pattern+. A String
      # of an encoding that is not ASCII-compatible is not ASCII only.
      def quick_value(value, pattern)
        quick_copy(value) if quick_ascii?(value, pattern)
      end

      # +value+, a String of ASCII characters, in UTF-8 and frozen.
      def quick_copy(value)
        if value.encoding == Encoding::UTF_8
          value.frozen? ? value : value.dup.freeze
        else
          value.dup.force_encoding(Encoding::UTF_8).freeze
        end
      end

      def quick_ascii?(value, pattern)
        value.instance_of?(String) && value.ascii_only? && value.match?(pattern)
      end

      # +string+, which this URI made, in UTF-8 and frozen.
      def quick_utf8(string)
        string.force_encoding(Encoding::UTF_8) unless string.encoding == Encoding::UTF_8
        string.freeze
      end

      # Applies a setter to the URL record of this URI, and replaces the
      # components with the result, unless the setter ignores +value+.
      # The setter is given +value+ with its strings converted to UTF-8.
      def update_whatwg_url(component, value)
        parser = self.parser
        url = parser.__send__(:url_record, self)
        return value unless yield(parser, url, utf8_value(parser, component, value))

        replace_url_components(parser.__send__(:to_components, url), value)
        value
      end

      # Replaces the components with +components+ of a URL record, as
      # WHATWG_Parser#split returns them. They are frozen, as a URL
      # changes only through its setters. The parser and the setters may
      # return +input+, the string or the strings given to them, as a
      # component, which is copied to be frozen. (Each is frozen here
      # with as few method calls as it can, as they make parsing slower;
      # nil and a frozen string stay as they are.)
      def replace_url_components(components, input = nil)
        components = foreign_components_copied(components, input) if input.is_a?(Array)
        scheme, userinfo, host, port, _registry, path, opaque, query, fragment = components
        user, password = userinfo ? userinfo.split(":", 2) : [nil, nil]
        @scheme = (scheme.equal?(input) ? scheme.dup : scheme).freeze
        @user = user&.freeze
        @password = password&.freeze
        @host = (host.equal?(input) ? host.dup : host).freeze
        @path = (path.equal?(input) ? path.dup : path).freeze
        @opaque = (opaque.equal?(input) ? opaque.dup : opaque).freeze
        @query = (query.equal?(input) ? query.dup : query).freeze
        @fragment = (fragment.equal?(input) ? fragment.dup : fragment).freeze
        # The default port of the scheme, as #default_port gives for a URL,
        # which this may not be marked as yet.
        @port = port ? port.to_i : SPECIAL_SCHEMES[@scheme]
      end

      # +components+ with those of the strings of +input+ copied.
      def foreign_components_copied(components, input)
        components.map { |c| input.any? { |i| i.equal?(c) } ? c.dup : c }
      end

      # +value+ of a getter, which is not frozen, frozen if this is a URL
      # and it is the value of +variable+, which this URI made.
      def frozen_variable(variable, value)
        whatwg_url? && value.equal?(instance_variable_get(variable)) ? value.freeze : value
      end

      # Any other value than a String, nil, an Integer for the port and an
      # Array of the user and the password for the userinfo is converted
      # with #to_str, as Ruby converts an object into a String implicitly,
      # and raises TypeError if it cannot be. The string of #to_str, which
      # is not the value given, is copied so that it is not frozen as a
      # component.
      def utf8_value(parser, component, value)
        case value
        when String
          parser.__send__(:to_utf8, binary_percent_encoded(value))
        when nil
          nil
        when Array
          raise TypeError, "no implicit conversion of Array into String" unless component == :userinfo
          value.map { |v| utf8_value(parser, :user, v) }
        when Integer
          raise TypeError, "no implicit conversion of Integer into String" unless component == :port
          value
        else
          str = String.try_convert(value) or
            raise TypeError, "no implicit conversion of #{value.class} into String"
          encoded = binary_percent_encoded(str)
          parser.__send__(:to_utf8, encoded.equal?(str) ? str.dup : encoded)
        end
      rescue InvalidURIError
        raise InvalidComponentError, "bad component(expected #{component} component): #{value.inspect}"
      end

      # +str+, a binary string as one read from a socket or a file, with
      # its bytes that are not ASCII percent-encoded, as the URL Standard
      # percent-encodes the UTF-8 bytes of a character, and as
      # Generic#query= percent-encodes any byte. A host is percent-decoded,
      # so the UTF-8 bytes of a domain are the domain. A string of another
      # encoding is given back as it is.
      def binary_percent_encoded(str)
        return str unless str.encoding == Encoding::BINARY && !str.ascii_only?
        str.gsub(/[\x80-\xFF]/n) { |byte| format("%%%02X", byte.ord) }.force_encoding(Encoding::UTF_8)
      end
    end

    Generic.prepend(URLMethods)
  end
end
