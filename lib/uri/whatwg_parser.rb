# frozen_string_literal: true

module URI
  # A parser for the WHATWG URL Standard (https://url.spec.whatwg.org/).
  #
  # Its instance URI::WHATWG_PARSER is the default parser.
  class WHATWG_Parser # :nodoc:
    # Before Ruby 4.0, which runs a require in a non-main Ractor in the
    # main Ractor, a require in a non-main Ractor is not safe.
    REQUIRE_IN_RACTOR_UNSAFE = !!defined?(Ractor) && (RUBY_VERSION.split(".").map(&:to_i) <=> [4, 0]) < 0
    private_constant :REQUIRE_IN_RACTOR_UNSAFE

    # Loads IDNA and the Unicode data that a domain that is not ASCII
    # needs, which are otherwise loaded on first use. Before Ruby 4.0, a
    # non-main Ractor cannot load them, and the first use there raises
    # Ractor::UnsafeError, so call this in the main Ractor before such a
    # use.
    def self.load_unicode_data
      idna.load_data
    end

    # IDNA, domain to ASCII for a domain that is not ASCII, which is
    # loaded on first use as its Unicode data is.
    def self.idna # :nodoc:
      require_unicode_data("idna") unless const_defined?(:IDNA_LOADED, false)
      IDNA
    end

    # Requires +feature+, IDNA or its Unicode data, unless a non-main
    # Ractor cannot require it safely.
    def self.require_unicode_data(feature) # :nodoc:
      if REQUIRE_IN_RACTOR_UNSAFE && Ractor.current != Ractor.main
        raise Ractor::UnsafeError,
          "the Unicode data of URI::WHATWG_Parser cannot be loaded in a non-main Ractor " \
          "before Ruby 4.0; call URI::WHATWG_Parser.load_unicode_data in the main Ractor first"
      end
      require_relative "whatwg_parser/#{feature}"
    end

    # A URL record (https://url.spec.whatwg.org/#concept-url). +path+ is an
    # Array of segments, or a String for an opaque path. +port+ is an
    # Integer, or nil when it is empty or the scheme's default port.
    URLRecord = Struct.new(:scheme, :username, :password, :host, :port, :path, :query, :fragment) # :nodoc:

    # Returns [scheme, userinfo, host, port, registry, path, opaque, query,
    # fragment], the same contract as URI::RFC3986_Parser#split.
    #
    # The URL Standard has no relative URL without a base URL, so a
    # relative reference, which has no scheme by the URL Standard, is split
    # by URI::RFC3986_PARSER.
    #
    # The components share frozen strings, such as a scheme and the path
    # "/", which a URL object takes as they are. #split gives copies of
    # them, as the components are the caller's.
    def split(uri) # :nodoc:
      uri = uri_string(uri)
      # The components that URI::RFC3986_PARSER gives, which it takes from
      # a MatchData, are not frozen.
      return RFC3986_PARSER.split(uri) if reference_start?(uri)
      components = quick_split(uri) || (scheme?(uri) ? to_components(basic_parse(uri)) : RFC3986_PARSER.split(uri))
      # A loop, which is quicker than Array#map here.
      i = 0
      while i < components.size
        c = components[i]
        components[i] = c.dup if c && c.frozen?
        i += 1
      end
      components
    end

    # Returns a URL, or a relative URI that URI::RFC3986_PARSER parses for
    # a relative reference, as #split splits it.
    def parse(uri) # :nodoc:
      uri = uri_string(uri)
      return RFC3986_PARSER.parse(uri) if reference_start?(uri)
      components = quick_split(uri)
      return build(components, uri) if components
      return RFC3986_PARSER.parse(uri) unless scheme?(uri)
      build(to_components(basic_parse(uri)), uri)
    end

    # Resolves each of +uris+ after the first against the result so far,
    # as #merge does.
    def join(*uris) # :nodoc:
      base = convert_to_uri(uris[0])
      i = 1
      while i < uris.size
        base = merge(base, uris[i])
        i += 1
      end
      base
    end

    # Component syntax used by URI::Generic's setters is shared with
    # URI::RFC3986_Parser.
    def regexp # :nodoc:
      RFC3986_PARSER.regexp
    end

    # Compatibility for RFC2396 parser
    def extract(str, schemes = nil, &block) # :nodoc:
      warn "URI::WHATWG_PARSER.extract is obsolete. Use URI::RFC2396_PARSER.extract explicitly.", uplevel: 1 if $VERBOSE
      RFC2396_PARSER.extract(str, schemes, &block)
    end

    # Compatibility for RFC2396 parser
    def make_regexp(schemes = nil) # :nodoc:
      warn "URI::WHATWG_PARSER.make_regexp is obsolete. Use URI::RFC2396_PARSER.make_regexp explicitly.", uplevel: 1 if $VERBOSE
      RFC2396_PARSER.make_regexp(schemes)
    end

    # Compatibility for RFC2396 parser
    def escape(str, unsafe = nil) # :nodoc:
      warn "URI::WHATWG_PARSER.escape is obsolete. Use URI::RFC2396_PARSER.escape explicitly.", uplevel: 1 if $VERBOSE
      unsafe ? RFC2396_PARSER.escape(str, unsafe) : RFC2396_PARSER.escape(str)
    end

    # Compatibility for RFC2396 parser
    def unescape(str, escaped = nil) # :nodoc:
      warn "URI::WHATWG_PARSER.unescape is obsolete. Use URI::RFC2396_PARSER.unescape explicitly.", uplevel: 1 if $VERBOSE
      escaped ? RFC2396_PARSER.unescape(str, escaped) : RFC2396_PARSER.unescape(str)
    end

    private

    # basic URL parser, with an optional +base+ URL record.
    def basic_parse(input, base = nil)
      input = preprocess(to_utf8(input))

      scheme, rest = parse_scheme(input)
      relative = scheme.nil?
      if relative
        # no scheme state
        raise InvalidURIError, "missing scheme: #{input.dump}" unless base
        if base.path.is_a?(String) && !rest.start_with?("#")
          raise InvalidURIError, "relative reference to a URL with an opaque path: #{input.dump}"
        end
        scheme = base.scheme
        # The file state handles a reference relative to a file URL.
        relative = false if scheme == "file"
      elsif base && scheme == base.scheme && scheme != "file" && SPECIAL_SCHEMES.key?(scheme)
        # special relative or authority state: two slashes start an
        # authority; anything else is relative to the base.
        relative = !rest.match?(TWO_SLASHES)
      end

      # Every state before the fragment state ends at the first "#", and
      # every state before the query state at the first "?" before it.
      rest, query, fragment = split_query_and_fragment(rest)

      url = URLRecord.new(scheme, "", "", nil, nil, [], nil, nil)
      special = SPECIAL_SCHEMES.key?(scheme)
      # query state and fragment state
      url.query = query && utf8_percent_encode(query, special ? SPECIAL_QUERY_PERCENT_ENCODE_SET : QUERY_PERCENT_ENCODE_SET)
      url.fragment = fragment && utf8_percent_encode(fragment, FRAGMENT_PERCENT_ENCODE_SET)

      if relative
        parse_relative(url, rest, base, special)
      elsif scheme == "file"
        parse_file(url, rest, base&.scheme == "file" ? base : nil)
      elsif special
        # special authority slashes state and special authority ignore
        # slashes state: skip any run of "/" or "\\".
        parse_authority(url, rest.sub(SPECIAL_AUTHORITY_SLASHES, ""), true)
      elsif rest.start_with?("/")
        # path or authority state
        if rest.start_with?("//")
          parse_authority(url, rest[2..-1], false)
        else
          url.path = parse_path(rest, false)
        end
      else
        url.path = parse_opaque_path(rest, query || fragment)
      end
      url
    end

    # The components of +input+ as #split returns them, read with one
    # regular expression, for a common URL whose components the basic URL
    # parser would leave as they are, apart from the case of the scheme
    # and the host, the dot segments of the path, and a default port.
    # Returns nil for any other URL, which the basic URL parser reads.
    def quick_split(input)
      return nil unless input.ascii_only?
      unless input.encoding == Encoding::UTF_8
        return nil unless input.encoding.ascii_compatible?
        input = input.dup.force_encoding(Encoding::UTF_8)
      end
      if QUICK_AUTHORITY_URL =~ input
        # A special URL with an empty host may have its authority after
        # more slashes.
        quick_authority_components($1, $2, $3, $4, $5, $6, $7, $8, $9) || quick_split_without_authority(input)
      elsif QUICK_OPAQUE_URL =~ input && !SPECIAL_SCHEMES.key?(scheme = $1.downcase)
        [scheme, nil, nil, nil, nil, nil, $3 ? "#{$2}?#{$3}" : $2, nil, $4]
      else
        quick_split_without_authority(input)
      end
    end

    def quick_split_with_authority(input)
      return nil unless QUICK_AUTHORITY_URL =~ input
      quick_authority_components($1, $2, $3, $4, $5, $6, $7, $8, $9)
    end

    # The components of a URL that QUICK_AUTHORITY_URL matches, given its
    # host as an IPv4 address in its serialization, a domain in lowercase,
    # or any other host.
    def quick_authority_components(scheme, userinfo, ipv4, domain, other_host, port, path, query, fragment)
      special = QUICK_SPECIAL_SCHEMES[scheme]
      if special
        scheme = special
        host = ipv4 || (domain ? quick_domain(domain) : quick_special_host(other_host))
        return nil unless host
        if scheme == "file"
          # A host of one letter and ":" is a Windows drive letter, which
          # starts the path.
          if port&.empty? && !userinfo && (drive = domain || other_host)&.match?(/\A[A-Za-z]\z/)
            return quick_split_with_authority("file:///#{drive}:#{path}#{"?#{query}" if query}#{"##{fragment}" if fragment}")
          end
          # A file URL has no userinfo or port, and "localhost" is its
          # empty host.
          return nil if userinfo || port
          host = "" if host == "localhost"
          path = quick_file_path(path)
          return nil unless path
        else
          return nil if host.empty?
          path = quick_path(path)
        end
        # The special-query percent-encode set has "'".
        query = query.gsub("'", "%27") if query&.include?("'")
      else
        return nil if SPECIAL_SCHEMES.key?(scheme = scheme.downcase)
        # An opaque host is left as it is, but an IPv6 address.
        host = ipv4 || domain || (other_host.start_with?("[") ? quick_ipv6_host(other_host) : other_host)
        return nil unless host
        return nil if host.empty? && (userinfo || port)
        # A URL that is not special has an empty path without one.
        path = path ? quick_path(path) : ""
      end

      if port
        if port.empty? || port == QUICK_DEFAULT_PORTS[scheme]
          port = nil
        elsif port.size > 4 || port.start_with?("0")
          # A port with leading zeros or out of range.
          number = port.to_i
          return nil if number > MAX_PORT
          port = number == SPECIAL_SCHEMES[scheme] ? nil : number.to_s
        end
      end

      if userinfo
        userinfo = quick_encode_userinfo(userinfo) if userinfo.match?(QUICK_USERINFO_TO_ENCODE)
        # An empty password, and an empty userinfo, are not serialized.
        userinfo = userinfo.chop if userinfo.end_with?(":")
        userinfo = nil if userinfo.empty?
      end
      [scheme, userinfo, host, port, nil, path, nil, query, fragment]
    end

    # +userinfo+, of the characters of QUICK_USERINFO, with the characters
    # in the userinfo percent-encode set percent-encoded: ";", "=", and
    # ":" but the first, which ends the username. One loop over the bytes
    # is quicker than String#gsub, or String#index for each of them.
    def quick_encode_userinfo(userinfo)
      encoded = ''.dup
      colon = false
      size = userinfo.bytesize
      start = 0
      i = 0
      while i < size
        encoding =
          case userinfo.getbyte(i)
          when 0x3B then "%3B" # ";"
          when 0x3D then "%3D" # "="
          when 0x3A # ":"
            if colon
              "%3A"
            else
              colon = true
              nil
            end
          end
        if encoding
          encoded << userinfo.byteslice(start, i - start) << encoding
          start = i + 1
        end
        i += 1
      end
      encoded << userinfo.byteslice(start, size - start)
    end

    # The components of a URL with a scheme that QUICK_AUTHORITY_URL does
    # not match: a special URL without two slashes after the scheme, whose
    # authority starts after any slashes, a file URL without a host, or a
    # URL that is not special without an authority.
    def quick_split_without_authority(input)
      return nil unless QUICK_SCHEME_PREFIX =~ input
      scheme = $1.downcase
      rest = $'
      if SPECIAL_SCHEMES.key?(scheme)
        slashes = rest[QUICK_LEADING_SLASHES].size
        if scheme == "file"
          return nil if slashes >= 2
          return quick_split_with_authority("file://#{"/" if slashes == 0}#{rest}")
        end
        return nil if slashes == 2
        return quick_split_with_authority("#{scheme}://#{rest[slashes..-1]}")
      end

      return nil if rest.start_with?("//")
      if rest.start_with?("/")
        return nil unless QUICK_PATH_REST =~ rest
        path = quick_path($1)
        # The serializer writes "/." before a path that starts with "//".
        path = "/.#{path}" if path.start_with?("//")
        [scheme, nil, nil, nil, nil, path, nil, $2, $3]
      else
        return nil unless QUICK_OPAQUE_REST =~ rest
        opaque = $2 ? "#{$1}?#{$2}" : $1
        [scheme, nil, nil, nil, nil, nil, opaque, nil, $3]
      end
    end

    # The serialization of +host+ of a special URL, which
    # QUICK_AUTHORITY_URL captures as other than a domain in lowercase, or
    # nil for a host that #parse_host reads or rejects.
    def quick_special_host(host)
      return quick_ipv6_host(host) if host.start_with?("[")
      return host if host.empty?

      host = host.include?("%") ? quick_percent_decode_domain(host) : host.downcase
      host && quick_domain(host)
    end

    # +host+, of the characters of QUICK_REG_NAME, percent-decoded in
    # lowercase, or nil for a host that is not ASCII, which needs IDNA, or
    # that has a forbidden domain code point. QUICK_REG_NAME has none but
    # "%", which is left by a byte that is not percent-encoded, or that
    # may be percent-encoded, so only those are checked. Splitting it at
    # "%" is quicker than String#gsub.
    def quick_percent_decode_domain(host)
      parts = host.split("%", -1)
      domain = parts[0].dup
      i = 1
      while i < parts.size
        part = parts[i]
        high = QUICK_DIGIT_VALUES[part.getbyte(0) || 0]
        low = QUICK_DIGIT_VALUES[part.getbyte(1) || 0]
        return nil unless high && low && high < 8
        byte = high << 4 | low
        return nil if QUICK_FORBIDDEN_DOMAIN_BYTES[byte]
        domain << QUICK_ASCII_CHARACTERS[byte] << part.byteslice(2, part.bytesize - 2)
        i += 1
      end
      domain.downcase!
      domain
    end

    # +domain+, an ASCII domain in lowercase, or the serialization of the
    # IPv4 address if it ends in a number, or nil for an invalid one.
    def quick_domain(domain)
      return domain unless QUICK_NUMBER_LAST_BYTES[domain.getbyte(-1)]
      # A domain of numbers ends in a number.
      address = quick_ipv4(domain)
      return serialize_ipv4(address) if address
      return domain unless domain.match?(QUICK_NUMBER_LABEL)
      serialize_ipv4(parse_ipv4(domain))
    rescue InvalidURIError
      nil
    end

    # The IPv4 address of +domain+ of up to four numbers and an optional
    # "." after them, read byte by byte, or nil for any other domain, and
    # for a number out of range, which #parse_ipv4 reads or rejects.
    def quick_ipv4(domain)
      size = domain.bytesize
      size -= 1 if domain.getbyte(size - 1) == 0x2E # "."
      address = 0
      count = 0
      i = 0
      while true
        radix = 10
        if domain.getbyte(i) == 0x30 && i + 1 < size # "0"
          byte = domain.getbyte(i + 1)
          if byte == 0x78 || byte == 0x58 # "x", "X"
            radix = 16
            i += 2
          elsif byte != 0x2E
            radix = 8
            i += 1
          end
        end
        start = i
        n = 0
        while i < size && (byte = domain.getbyte(i)) != 0x2E
          digit = QUICK_DIGIT_VALUES[byte]
          return nil unless digit && digit < radix
          n = n * radix + digit
          return nil if n > 0xFFFFFFFF
          i += 1
        end
        # An empty number but "0x".
        return nil if i == start && radix != 16
        count += 1
        return nil if count > 4
        return n < 1 << (8 * (5 - count)) ? address | n : nil if i >= size
        return nil if n > 255
        address |= n << (8 * (4 - count))
        i += 1
      end
    end

    # The serialization of an IP-literal +host+, or nil for one that
    # #parse_ipv6 reads or rejects.
    def quick_ipv6_host(host)
      ipv6 = host[1..-2]
      # An address with every piece in four digits, read by the offsets of
      # its pieces, which no other address has.
      if ipv6.size == 39
        if ipv6.match?(QUICK_FULL_IPV6)
          return "[#{serialize_ipv6([
            ipv6[0, 4].hex, ipv6[5, 4].hex, ipv6[10, 4].hex, ipv6[15, 4].hex,
            ipv6[20, 4].hex, ipv6[25, 4].hex, ipv6[30, 4].hex, ipv6[35, 4].hex,
          ])}]"
        end
      elsif quick_serialized_ipv6?(ipv6)
        return host
      end
      # An address in its serialization but for its case.
      if ipv6.match?(QUICK_UPPER_HEX)
        lower = ipv6.downcase
        return "[#{lower}]" if quick_serialized_ipv6?(lower)
      end
      # An IPv4-mapped address has its IPv4 address in two pieces, after
      # five pieces of zero, which are longer than any other run of zeros.
      if QUICK_IPV4_MAPPED =~ ipv6
        return "[::ffff:#{($1.to_i << 8 | $2.to_i).to_s(16)}:#{($3.to_i << 8 | $4.to_i).to_s(16)}]"
      end
      address = quick_parse_ipv6(ipv6)
      address && "[#{serialize_ipv6(address)}]"
    end

    # Whether +ipv6+ is an IPv6 address in its serialization: with "::"
    # for the first longest run of two or more zero pieces, or of eight
    # pieces without such a run, in lowercase without a leading zero.
    def quick_serialized_ipv6?(ipv6)
      colons = ipv6.count(":")
      if colons <= 6
        ipv6.match?(QUICK_SERIALIZED_IPV6)
      else
        colons == 7 && ipv6.match?(QUICK_SERIALIZED_EIGHT_IPV6) && !ipv6.match?(QUICK_ZERO_PIECES)
      end
    end

    # The path of a file URL, with its dot segments removed and its
    # Windows drive letter normalized, or nil for a path with a Windows
    # drive letter after its first segment, which may become the first
    # one when the dot segments are removed.
    def quick_file_path(path)
      return quick_path(path) unless path&.match?(QUICK_DRIVE_SEGMENT)
      return nil unless QUICK_FILE_DRIVE_PATH =~ path
      drive = $1
      rest = $2
      return nil if rest&.match?(QUICK_DRIVE_SEGMENT)
      "/#{drive}:#{rest && quick_path(rest)}"
    end

    # The components of +reference+ resolved against +base+, as #split
    # returns them, for a common reference against a URL with a special
    # scheme other than file, which the basic URL parser would resolve as
    # #quick_split reads a URL. Returns nil for any other reference or
    # base, which the basic URL parser resolves.
    def quick_resolve(base, reference)
      scheme = base.scheme
      return nil unless QUICK_SCHEMES.key?(scheme) && base.__send__(:whatwg_url?)
      return nil unless reference.ascii_only?
      unless reference.encoding == Encoding::UTF_8
        return nil unless reference.encoding.ascii_compatible?
        reference = reference.dup.force_encoding(Encoding::UTF_8)
      end

      # A reference with a scheme or an authority is read as a URL, but
      # one with the scheme of +base+ and no authority is relative.
      if QUICK_SCHEME_PREFIX =~ reference
        return nil if $1.downcase == scheme && !$'.start_with?("//")
        return quick_split(reference)
      end
      return quick_split("#{scheme}:#{reference}") if reference.start_with?("//")

      return nil unless QUICK_RELATIVE_REFERENCE =~ reference
      path, query, fragment = $1, $2, $3
      if path.empty?
        path = base.__send__(:url_path).dup
        query = base.query&.dup unless query
      elsif path.start_with?("/")
        path = quick_path(path)
      else
        base_path = base.__send__(:url_path)
        path = quick_path("#{base_path[0, base_path.rindex("/") + 1]}#{path}")
      end
      port = base.port
      port = nil if port == SPECIAL_SCHEMES[scheme]
      [scheme, base.userinfo&.dup, base.host.dup, port&.to_s, nil, path, nil, query, fragment]
    end

    # The pieces of an IPv6 address without an IPv4 part, or nil for any
    # other address, which #parse_ipv6 reads.
    def quick_parse_ipv6(input)
      return nil unless input.match?(QUICK_IPV6_CHARACTERS)
      # An IPv4 address in the last two pieces, which two pieces of zero
      # stand for until it replaces them.
      if input.include?(".")
        return nil unless QUICK_IPV6_WITH_IPV4 =~ input
        # A "." before the IPv4 address is not a hexadecimal digit.
        return nil if $1.include?(".")
        ipv4 = [$2.to_i << 8 | $3.to_i, $4.to_i << 8 | $5.to_i]
        input = "#{$1}0:0"
      end
      pieces = input.split(":", -1)
      first = 0
      last = pieces.size - 1
      return nil if last < 0
      # A leading or a trailing "::" leaves two empty pieces.
      if pieces[0].empty?
        return nil unless last > 0 && pieces[1].empty?
        first = 1
      end
      if pieces[last].empty?
        return nil unless last > first && pieces[last - 1].empty?
        last -= 1
      end
      return nil if last - first > 7

      address = []
      compress = nil
      while first <= last
        piece = pieces[first]
        if piece.empty?
          return nil if compress
          compress = address.size
        else
          return nil if piece.size > 4
          address << piece.to_i(16)
        end
        first += 1
      end
      if compress
        zeros = 8 - address.size
        return nil if zeros < 1
        address[compress, 0] = QUICK_ZEROS[zeros]
      else
        return nil unless address.size == 8
      end
      address[6], address[7] = ipv4 if ipv4
      address
    end

    # The length up to which #quick_path removes the dot segments of a
    # path in place, which is quicker for a short path but takes a time
    # quadratic in its length.
    QUICK_SHORT_PATH = 1024

    # The path of a special URL, with its dot segments removed. A missing
    # path is "/".
    def quick_path(path)
      return "/" if path.nil? || path.empty?
      return path unless path.include?("/.") || (path.include?("/%2") && path.match?(QUICK_DOT_SEGMENT))
      return remove_dot_segments_in_place(path) if path.size <= QUICK_SHORT_PATH && !path.include?("%")
      remove_dot_segments(path)
    end

    # Removes the dot segments, written as "." and "..", of a short +path+
    # in place. A single-dot segment never removes another segment, so
    # they are removed first, and then each double-dot segment from the
    # left with the segment before it.
    def remove_dot_segments_in_place(path)
      path = path.dup
      while (i = path.index("/./"))
        path[i, 2] = ""
      end
      path.chop! if path.end_with?("/.")
      while (i = path.index("/../"))
        start = previous_segment(path, i)
        path[start, i + 3 - start] = ""
      end
      # A path that ends in a double-dot segment keeps its last "/".
      if path.end_with?("/..")
        start = previous_segment(path, path.size - 3) + 1
        path[start, path.size - start] = ""
      end
      path
    end

    # The index of the "/" before the segment that ends at +i+ in +path+,
    # or 0 if there is no such segment.
    def previous_segment(path, i)
      i == 0 ? 0 : path.rindex("/", i - 1)
    end

    # Removes the dot segments of +path+, which may be written with
    # "%2e", reading the segments once from the left, so the time is
    # linear in the length of the path.
    def remove_dot_segments(path)
      buffers = path.split("/", -1)
      last = buffers.size - 1
      segments = []
      i = 1
      while i <= last
        buffer = buffers[i]
        dots = buffer.start_with?(".", "%") ? dot_segment(buffer) : 0
        if dots == 0
          segments << buffer
        else
          segments.pop if dots == 2
          # A path that ends in a dot segment keeps its last "/".
          segments << "" if i == last
        end
        i += 1
      end
      "/#{segments.join("/")}"
    end

    # 1 for a single-dot segment, 2 for a double-dot segment, or 0.
    def dot_segment(buffer)
      if single_dot_segment?(buffer)
        1
      elsif double_dot_segment?(buffer)
        2
      else
        0
      end
    end

    # relative state and relative slash state. +rest+ is the input after
    # any scheme, without query and fragment, which +url+ already has.
    def parse_relative(url, rest, base, special)
      if base.path.is_a?(String)
        # no scheme state, for a base with an opaque path: only a
        # fragment may be given.
        url.path = base.path
        url.query = base.query
        return
      end

      if rest.start_with?("/") || (special && rest.start_with?("\\"))
        # relative slash state
        if special && rest.match?(TWO_SLASHES)
          return parse_authority(url, rest.sub(SPECIAL_AUTHORITY_SLASHES, ""), true)
        elsif !special && rest.start_with?("//")
          return parse_authority(url, rest[2..-1], false)
        end
        copy_authority(url, base)
        url.path = parse_path(rest, special)
      else
        copy_authority(url, base)
        if rest.empty?
          # c is EOF, "?" or "#": the base path, and the base query unless
          # a query is given.
          url.path = base.path.dup
          url.query = base.query if url.query.nil?
        else
          path = base.path.dup
          shorten(path, false)
          url.path = parse_path(rest, special, path)
        end
      end
    end

    # file state, file slash state and file host state. +base+ is the
    # base URL if it is a file URL. +rest+ is the input after any scheme,
    # without query and fragment, which +url+ already has.
    def parse_file(url, rest, base)
      url.host = ""
      if rest.start_with?("/", "\\")
        rest = rest[1..-1]
        # file slash state
        return parse_file_host(url, rest[1..-1]) if rest.start_with?("/", "\\")
        if base
          url.host = base.host
          if !starts_with_windows_drive_letter?(rest) && normalized_windows_drive_letter?(base.path[0])
            url.path = [base.path[0]]
          end
        end
        url.path = parse_path(rest, true, url.path, file: true, start: false)
      elsif base
        url.host = base.host
        url.path = base.path.dup
        if rest.empty?
          # c is EOF, "?" or "#": the base query too, unless a query is given.
          url.query = base.query if url.query.nil?
        else
          if starts_with_windows_drive_letter?(rest)
            url.path = []
          else
            shorten(url.path, true)
          end
          url.path = parse_path(rest, true, url.path, file: true, start: false)
        end
      else
        url.path = parse_path(rest, true, [], file: true, start: false)
      end
    end

    # file host state. +rest+ starts after the two slashes.
    def parse_file_host(url, rest)
      host_end = rest.index(SPECIAL_PATH_SEPARATOR) || rest.size
      buffer = rest[0, host_end]
      if windows_drive_letter?(buffer)
        # The buffer is not a host but the start of the path.
        url.path = parse_path(rest, true, [], file: true, start: false)
        return
      end
      url.host = file_host(buffer)
      url.path = parse_path(rest[host_end..-1], true, [], file: true)
    end

    # The host of a file URL, which is empty for an empty +buffer+ or
    # localhost.
    def file_host(buffer)
      return "" if buffer.empty?
      host = parse_host(buffer, true)
      host == "localhost" ? "" : host
    end

    # https://url.spec.whatwg.org/#windows-drive-letter
    def windows_drive_letter?(string)
      string.match?(WINDOWS_DRIVE_LETTER)
    end

    def normalized_windows_drive_letter?(string)
      string.to_s.match?(NORMALIZED_WINDOWS_DRIVE_LETTER)
    end

    # https://url.spec.whatwg.org/#start-with-a-windows-drive-letter
    def starts_with_windows_drive_letter?(string)
      string.match?(STARTS_WITH_WINDOWS_DRIVE_LETTER)
    end

    # shorten a URL's path: a file URL's path that is only a normalized
    # Windows drive letter is kept.
    def shorten(path, file)
      return if file && path.size == 1 && normalized_windows_drive_letter?(path[0])
      path.pop
    end

    def copy_authority(url, base)
      url.username = base.username
      url.password = base.password
      url.host = base.host
      url.port = base.port
    end

    # Creates the URI object for +components+.
    #
    # Scheme-specific classes are used only for the schemes in
    # SCHEMES_WITH_CLASS, whose rules agree with the URL Standard; any
    # other scheme gets URI::Generic. (URI::MailTo validates the opaque
    # part, and URI::LDAP omits its default port. URI::FTP reads its
    # typecode from the path of a URL, which the URL Standard leaves.)
    #
    # The components are those of a URL record, already serialized, so
    # they are set as they are, without the constructor, which would check
    # and escape them again by RFC 3986 rules.
    #
    # +input+ is the string given to the parser, which may be returned as
    # a component and is not frozen with the components.
    def build(components, input = nil)
      scheme = components[0]
      uri = scheme_class(scheme).allocate
      # Marked as a URL first, as the default port of the scheme is that
      # of a URL (21 for ftp even as URI::Generic).
      uri.__send__(:whatwg_url!, self, true)
      uri.__send__(:replace_url_components, components, input)
      uri
    end

    # The class of the URI module for +scheme+ of SCHEMES_WITH_CLASS, which
    # a class registered for the scheme with URI.register_scheme does not
    # replace, or URI::Generic.
    def scheme_class(scheme)
      URL_CLASSES[scheme] || Generic
    end

    # Whether +klass+ is the class of #scheme_class for +scheme+.
    def of_scheme_class?(klass, scheme)
      klass.equal?(scheme_class(scheme))
    end

    # Makes +uri+, which URI::Generic.new built with this parser or, while
    # URI.parser is this parser, without one, a URL, as if its string were
    # parsed. Only an absolute URI of a class that this parser builds
    # becomes one: the URL Standard has no relative URL without a base,
    # a special URL other than a file URL has a host, and the other
    # classes follow their own RFCs, so any other URI is left without a
    # parser, which is URI::RFC3986_PARSER for a URI that is not a URL.
    # So URI::HTTP.build(path: "/a", query: "q") still gives the
    # request URI "/a?q".
    def adopt(uri)
      unless adopts?(uri.class, uri.scheme, uri.host)
        uri.__send__(:unbind_parser)
        return
      end

      str = uri.to_s
      begin
        components = quick_split(str) || to_components(basic_parse(str))
      rescue InvalidURIError => e
        # The components that do not make a URL are bad components.
        raise InvalidComponentError, e.message
      end
      # The string may be read with other components, as "a/b:p" is read
      # without a scheme and "a:b:p" with the scheme "a". The host is
      # checked too, so that a string such as "http:/a" is never read with
      # the host "a", though a URI of a special scheme without a host is
      # not adopted. (A file URL without a host has the empty host.)
      if components[0] != uri.scheme.downcase
        raise InvalidComponentError, "the scheme of the URI changes when it is read as a URL: #{str.dump}"
      end
      # The host of a file URL that the host parser reads as "localhost", in
      # any case, becomes the empty host.
      if empty_host?(uri.host) != empty_host?(components[2]) && !(components[0] == "file" && components[2] == "")
        raise InvalidComponentError, "the host of the URI changes when it is read as a URL: #{str.dump}"
      end
      # A component may be read as part of another, as a "/" in the
      # userinfo ends the authority, so that the URL would have another
      # host than the one given.
      unless components_kept?(uri, components)
        raise InvalidComponentError, "the components of the URI change when it is read as a URL: #{str.dump}"
      end
      # Generic#to_s leaves out the default port of the class, which is
      # not the default port of another scheme, and is a port.
      port = uri.port
      if port && components[2] && !components[3] && port == uri.default_port && port != SPECIAL_SCHEMES[components[0]]
        components[3] = port.to_s
      end
      uri.__send__(:replace_url_components, components)
      uri.__send__(:whatwg_url!, self)
    end

    def empty_host?(host)
      host.nil? || host.empty?
    end

    # Whether +components+, which the string of +uri+ is read as, have the
    # components of +uri+ where it has them: the userinfo, the host, the
    # port, the query and the fragment. A component that is read as part
    # of another changes one of these.
    def components_kept?(uri, components)
      scheme, userinfo, _, port, _, _, opaque, query, fragment = components
      # An empty userinfo, and an empty user and password, are not
      # serialized.
      given = uri.userinfo
      return false if (given.nil? || given.empty? || given == ":") != userinfo.nil?
      return false unless host_kept?(uri.host, scheme)
      # The default port of the scheme, or of the class, is left out.
      if uri.port.nil?
        return false if port
      elsif port.nil?
        return false unless uri.port == SPECIAL_SCHEMES[scheme] || uri.port == uri.default_port
      end
      # The query of an opaque URI is in its opaque part.
      return false if !opaque && !uri.opaque && uri.query.nil? != query.nil?
      uri.fragment.nil? == fragment.nil?
    end

    # Whether +given+, the host of a URI, is read as the host of a URL of
    # +scheme+ as a whole. A character that ends the authority, or a "@"
    # that ends the userinfo, puts the part of +given+ before it into
    # another component. A ":" puts the part after it into the port, which
    # #components_kept? checks, and the host parser rejects any other
    # character, so that the string is not read as a URL.
    def host_kept?(given, scheme)
      return true if empty_host?(given)
      !given.match?(SPECIAL_SCHEMES.key?(scheme) ? SPECIAL_HOST_END : HOST_END)
    end

    HOST_END = %r{[/?#@]} # :nodoc:
    SPECIAL_HOST_END = %r{[/?#@\\]} # :nodoc:

    # Whether a URI with +scheme+ and +host+ misses the host that a URL of
    # the scheme has.
    def host_missing?(scheme, host)
      return false unless empty_host?(host)
      scheme = scheme.downcase
      SPECIAL_SCHEMES.key?(scheme) && scheme != "file"
    end

    # Whether #adopt makes a URI of +klass+ with +scheme+ and +host+ a URL.
    def adopts?(klass, scheme, host)
      return false unless scheme
      return false if host_missing?(scheme, host)
      # The classes that #build gives, which are those of the URI module for
      # SCHEMES_WITH_CLASS. A class that is not loaded, as when uri/file
      # is required alone, is not +klass+.
      return true if klass == Generic
      # The class of the scheme first, which most URIs are of.
      klass.equal?(URL_CLASSES[scheme]) || URL_CLASSES.value?(klass)
    end

    # The names of the classes of the URI module for SCHEMES_WITH_CLASS, by
    # their schemes.
    ADOPTED_CLASS_NAMES = %i[HTTP HTTPS WS WSS FTP File].map { |name| [name.to_s.downcase, name] }.to_h.freeze # :nodoc:
    private_constant :ADOPTED_CLASS_NAMES

    # The classes of the URI module for SCHEMES_WITH_CLASS that are loaded,
    # by their schemes. Each is added when it registers its scheme with
    # URI.register_scheme as it is loaded. A class registered for the
    # scheme in place of it does not replace it. The Hash is frozen, and
    # the constant is set again to add a class, so that any Ractor can read
    # it, which cannot read an instance variable of a class before Ruby 3.1.
    URL_CLASSES = {}.freeze # :nodoc:

    # Adds +klass+ registered for +scheme+ to URL_CLASSES if it is the class
    # of the URI module for the scheme.
    def self.class_registered(scheme, klass) # :nodoc:
      scheme = scheme.to_s.downcase
      name = ADOPTED_CLASS_NAMES[scheme]
      return unless name && URI.const_defined?(name, false) && URI.const_get(name, false).equal?(klass)
      return if URL_CLASSES[scheme].equal?(klass)
      classes = URL_CLASSES.merge(scheme.freeze => klass).freeze
      remove_const(:URL_CLASSES)
      const_set(:URL_CLASSES, classes)
    end
    private_class_method :class_registered

    # The components of the URL that #adopt makes of +uri+, a URI of
    # +scheme+, +userinfo+, +host+, +port+, +registry+, +path+, +opaque+,
    # +query+ and +fragment+ that is being made, as #quick_split reads its
    # string, without making it. They are made for components that the
    # setters of URI::Generic would take as they are, or nil for any other
    # components, which #adopt reads after the setters.
    def quick_build_components(uri, scheme, userinfo, host, port, registry, path, opaque, query, fragment)
      return nil if registry || opaque
      # URI::File has setters of its own.
      class_name = uri.class.name
      return nil if QUICK_BUILD_EXCLUDED_CLASSES.include?(class_name)
      if class_name == "URI::FTP"
        # Generic#check_path reads the path of another scheme as RFC 3986,
        # and #adopt reads it as the URL Standard.
        return nil unless scheme.instance_of?(String) && scheme.casecmp?("ftp")
        # The path of URI::FTP is from the login directory, as FTP#set_path
        # takes it, and its typecode is read from the end of the path of
        # the URL by FTP#replace_url_components.
        # A relative path whose first segment has ":" is rejected by
        # Generic#check_path, which the other paths pass. A path with a
        # newline, after which FTP#set_path may change "/" too, is not
        # taken by #quick_build_string.
        return nil unless path.instance_of?(String)
        if path.start_with?("/")
          path = "/%2F#{path[1..-1]}"
        else
          colon = path.index(":")
          return nil if colon && !((slash = path.index("/")) && slash < colon)
          path = "/#{path}"
        end
      end
      scheme = quick_build_string(scheme, QUICK_BUILD_SCHEME) or return nil
      scheme = scheme.downcase
      host = quick_build_string(host, QUICK_BUILD_HOST) or return nil
      return nil unless adopts?(uri.class, scheme, host)

      domain = host if host.match?(QUICK_BUILD_DOMAIN)
      if userinfo
        userinfo = quick_build_string(userinfo, QUICK_BUILD_USERINFO) or return nil
      end
      if port
        case port
        when Integer
          return nil if port < 0
        when String
          return nil unless port.match?(QUICK_BUILD_PORT)
          port = port.empty? ? nil : port.to_i
        else
          return nil
        end
        # The default port of the scheme, which the string of a URL leaves
        # out, not that of the class.
        port = nil if port == SPECIAL_SCHEMES[scheme]
      end
      if path
        if path.empty?
          path = nil
        else
          path = quick_build_string(path, QUICK_BUILD_PATH) or return nil
        end
      end
      if query
        query = quick_build_string(query, QUICK_BUILD_QUERY) or return nil
      end
      if fragment
        fragment = quick_build_string(fragment, QUICK_BUILD_FRAGMENT) or return nil
      end
      quick_authority_components(scheme, userinfo, nil, domain, domain ? nil : host, port&.to_s, path, query, fragment)
    end

    # A copy of +value+ in UTF-8 if it is an ASCII String that +pattern+
    # matches, or nil.
    def quick_build_string(value, pattern)
      return nil unless value.instance_of?(String) && value.encoding.ascii_compatible? && value.ascii_only? && value.match?(pattern)
      value.encoding == Encoding::UTF_8 ? value.dup : value.dup.force_encoding(Encoding::UTF_8)
    end

    # +host+ of a URI with +scheme+ that #adopt makes a URL, checked to
    # be read as a host from its string instead of by RFC 3986, so that
    # #adopt reads it as the host of the URL Standard, or fails. A host with
    # ":" is an IPv6 address, as by Generic#hostname=.
    def url_host(_scheme, host)
      return host if host.nil?
      host = "[#{host}]" if host.include?(":") && !(host.start_with?("[") && host.end_with?("]"))
      valid =
        if host.start_with?("[")
          host.match?(URL_HOST_IPV6)
        else
          !host.match?(FORBIDDEN_HOST_CODE_POINT)
        end
      raise InvalidComponentError, "bad component(expected host component): #{host}" unless valid
      host
    end

    # The URL record as the components of URI::RFC3986_Parser#split.
    def to_components(url)
      userinfo =
        if url.password.empty?
          url.username.empty? ? nil : url.username
        else
          "#{url.username}:#{url.password}"
        end
      port = url.port&.to_s

      if url.path.is_a?(String)
        # The query is kept inside opaque, as URI::RFC3986_Parser does,
        # since URI::Generic does not serialize the query of an opaque URI.
        opaque = url.query ? "#{url.path}?#{url.query}" : url.path
        [url.scheme, userinfo, url.host, port, nil, nil, opaque, nil, url.fragment]
      else
        path = serialize_path(url.path)
        # The URL serializer writes "/." before a hostless path that would
        # otherwise start with "//", so it is not mistaken for an
        # authority when reparsed.
        path = "/.#{path}" if url.host.nil? && url.path.size > 1 && url.path[0].empty?
        [url.scheme, userinfo, url.host, port, nil, path, nil, url.query, url.fragment]
      end
    end

    # The URL record of +uri+. The components of a URI that this parser
    # built are those of a URL record, already serialized, so the record
    # is rebuilt from them, the reverse of #to_components; any other URI
    # is parsed. The strings are copied, as a URI built from the record
    # must not share them with +uri+.
    def url_record(uri)
      return basic_parse(uri.to_s) unless uri.__send__(:whatwg_url?)

      scheme = uri.scheme.dup
      port = uri.port == SPECIAL_SCHEMES[scheme] ? nil : uri.port
      url = URLRecord.new(scheme, uri.user.to_s.dup, uri.password.to_s.dup, uri.host&.dup, port, nil,
                          uri.query&.dup, uri.fragment&.dup)
      if uri.opaque
        path, question, query = uri.opaque.partition("?")
        url.path = path
        url.query = question.empty? ? nil : query
      else
        path = uri.__send__(:url_path)
        path = path[2..-1] if url.host.nil? && path.start_with?("/.//")
        # Each segment follows a "/".
        url.path = path.split("/", -1).drop(1)
      end
      url
    end

    def split_query_and_fragment(rest)
      rest, hash, fragment = rest.partition("#")
      fragment = nil if hash.empty?
      rest, question, query = rest.partition("?")
      query = nil if question.empty?
      [rest, query, fragment]
    end

    # opaque path state: code points in the C0 control percent-encode set
    # are percent-encoded, and a space right before "?" or "#" (when
    # +followed+ by a query or fragment) is written as "%20".
    def parse_opaque_path(input, followed)
      opaque = utf8_percent_encode(input, C0_CONTROL_PERCENT_ENCODE_SET)
      followed ? opaque.sub(TRAILING_SPACE, "%20") : opaque
    end

    # https://url.spec.whatwg.org/#special-scheme
    SPECIAL_SCHEMES = {
      "ftp" => 21,
      "file" => nil,
      "http" => 80,
      "https" => 443,
      "ws" => 80,
      "wss" => 443,
    }.freeze # :nodoc:

    SCHEMES_WITH_CLASS = %w[http https ws wss ftp file].freeze # :nodoc:

    # scheme start state and scheme state: an ASCII alpha followed by
    # ASCII alphanumerics, "+", "-" or ".", up to the first ":".
    SCHEME = /\A[A-Za-z][A-Za-z0-9+\-.]*:/ # :nodoc:

    SPECIAL_AUTHORITY_SLASHES = %r{\A[/\\]*} # :nodoc:
    # Two of "/" or "\\", which start an authority in a special URL.
    TWO_SLASHES = %r{\A[/\\]{2}} # :nodoc:
    WINDOWS_DRIVE_LETTER = /\A[A-Za-z][:|]\z/ # :nodoc:
    NORMALIZED_WINDOWS_DRIVE_LETTER = /\A[A-Za-z]:\z/ # :nodoc:
    STARTS_WITH_WINDOWS_DRIVE_LETTER = %r{\A[A-Za-z][:|](?:\z|[/\\?#])} # :nodoc:
    AUTHORITY_END = %r{[/?#]} # :nodoc:
    SPECIAL_AUTHORITY_END = %r{[/?#\\]} # :nodoc:

    # https://url.spec.whatwg.org/#forbidden-host-code-point
    FORBIDDEN_HOST_CODE_POINT = %r{[\x00\t\n\r #/:<>?@\[\\\]^|]} # :nodoc:
    # https://url.spec.whatwg.org/#forbidden-domain-code-point
    # (forbidden host code points, C0 controls, "%" and U+007F DELETE)
    FORBIDDEN_DOMAIN_CODE_POINT = %r{[\x00-\x20#/:<>?@\[\\\]^|%\x7F]} # :nodoc:
    # Percent-encode sets, https://url.spec.whatwg.org/#percent-encoded-bytes.
    # Each one adds to the previous one; [^\x00-\x7E] is every code point
    # greater than U+007E.
    #
    # C0 controls and code points greater than U+007E
    C0_CONTROL_PERCENT_ENCODE_SET = /[\x00-\x1F]|[^\x00-\x7E]/ # :nodoc:
    # + U+0020 SPACE, U+0022 ("), U+003C (<), U+003E (>), U+0060 (`)
    FRAGMENT_PERCENT_ENCODE_SET = /[\x00-\x20"<>`]|[^\x00-\x7E]/ # :nodoc:
    # C0 control set + U+0020 SPACE, U+0022 ("), U+0023 (#), U+003C (<), U+003E (>)
    QUERY_PERCENT_ENCODE_SET = /[\x00-\x20"#<>]|[^\x00-\x7E]/ # :nodoc:
    # query set + U+0027 (')
    SPECIAL_QUERY_PERCENT_ENCODE_SET = /[\x00-\x20"#<>']|[^\x00-\x7E]/ # :nodoc:
    # query set + U+003F (?), U+005E (^), U+0060 (`), U+007B ({), U+007D (})
    PATH_PERCENT_ENCODE_SET = /[\x00-\x20"#<>?^`{}]|[^\x00-\x7E]/ # :nodoc:
    # path set + U+002F (/), U+003A (:), U+003B (;), U+003D (=), U+0040 (@),
    # U+005B ([) to U+005E (^), U+007C (|)
    USERINFO_PERCENT_ENCODE_SET = %r{[\x00-\x20"#<>?^`{}/:;=@\[\\\]|]|[^\x00-\x7E]} # :nodoc:
    PERCENT_ENCODED_BYTE = /%[0-9A-Fa-f]{2}/ # :nodoc:
    # The percent-encoding of each ASCII character.
    PERCENT_ENCODING = (0..127).map { |byte| [byte.chr.freeze, format("%%%02X", byte).freeze] }.to_h.freeze # :nodoc:

    ASCII_DIGITS = /\A[0-9]+\z/ # :nodoc:

    # A class of the printable ASCII characters other than +excluded+.
    def self.printable_ascii_class(excluded)
      chars = (0x21..0x7E).map(&:chr).reject { |c| excluded.include?(c) }
      "[#{chars.map { |c| Regexp.escape(c) }.join}]"
    end
    private_class_method :printable_ascii_class

    # The characters of RFC 3986 that the percent-encode sets leave as they
    # are, or that #quick_split encodes itself, and that no state of the
    # basic URL parser treats specially.
    QUICK_USERINFO = "[A-Za-z0-9!$%&'()*+,\\-._~;=:]" # :nodoc:
    QUICK_REG_NAME = "[A-Za-z0-9!$%&'()*+,\\-._~;=]" # :nodoc:
    QUICK_PATH = printable_ascii_class(%(\\"\#<>?^`{})) # :nodoc:
    QUICK_QUERY = printable_ascii_class(%("\#<>)) # :nodoc:
    QUICK_SPECIAL_QUERY = printable_ascii_class(%("\#<>')) # :nodoc:
    QUICK_FRAGMENT = printable_ascii_class(%("<>`)) # :nodoc:
    QUICK_OPAQUE = printable_ascii_class("?#") # :nodoc:

    # A URL with an authority: a scheme, "//", an optional userinfo, a
    # host, an optional port of digits, and an optional path, query and
    # fragment. An IPv4 address in its serialization, a domain in
    # lowercase of letters, digits, "-" and "_" without an empty label,
    # and any other host, a reg-name or an IP-literal of RFC 3986, are
    # captured apart.
    QUICK_AUTHORITY_URL = %r{\A([A-Za-z][A-Za-z0-9+\-.]*)://
      (?:(#{QUICK_USERINFO}*)@)?
      (?:((?:(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(?=[:/?\#]|\z))
        |([a-z0-9_\-]+(?:\.[a-z0-9_\-]+)*)
        |(#{QUICK_REG_NAME}*|\[[^\[\]/?\#@]*\]))
      (?::([0-9]*))?
      (/#{QUICK_PATH}*)?
      (?:\?(#{QUICK_QUERY}*))?
      (?:\#(#{QUICK_FRAGMENT}*))?\z}x # :nodoc:

    # A scheme and ":", followed by what #quick_split_without_authority
    # reads.
    QUICK_SCHEME_PREFIX = /\A([A-Za-z][A-Za-z0-9+\-.]*):/ # :nodoc:
    # A string that starts with no scheme, even after #preprocess: with a
    # character that no scheme starts with, which is not a C0 control or
    # space that #preprocess removes before it, or with the characters of
    # a scheme up to the end or to a character that is not ":", nor a tab
    # or newline that #preprocess removes, so that ":" may follow them.
    QUICK_WITHOUT_SCHEME = /\A(?:[^A-Za-z\x00-\x20]|[A-Za-z][A-Za-z0-9+\-.]*(?:\z|[^A-Za-z0-9+\-.:\t\n\r]))/ # :nodoc:
    QUICK_LEADING_SLASHES = %r{\A/*} # :nodoc:
    # A path that starts with "/" but not "//", and an optional query and
    # fragment.
    QUICK_PATH_REST = %r{\A(/(?!/)#{QUICK_PATH}*)(?:\?(#{QUICK_QUERY}*))?(?:\#(#{QUICK_FRAGMENT}*))?\z} # :nodoc:
    # An opaque path, which does not start with "/", and an optional query
    # and fragment.
    QUICK_OPAQUE_REST = %r{\A((?!/)#{QUICK_OPAQUE}*)(?:\?(#{QUICK_QUERY}*))?(?:\#(#{QUICK_FRAGMENT}*))?\z} # :nodoc:

    # The last bytes of a domain that may end in a number: a digit, "a" to
    # "f", "x", or "." after the last label.
    QUICK_NUMBER_LAST_BYTES = [*"0".."9", *"a".."f", "x", "."].map { |c| [c.ord, true] }.to_h.freeze # :nodoc:
    # The last label of a domain that ends in a number, and an optional
    # "." after it.
    QUICK_NUMBER_LABEL = /(?:\A|\.)(?:[0-9]+|0x[0-9a-f]*)\.?\z/ # :nodoc:
    # The ASCII characters and whether they are forbidden domain code
    # points, by their bytes.
    QUICK_ASCII_CHARACTERS = Array.new(0x80) { |byte| byte.chr.freeze }.freeze # :nodoc:
    QUICK_FORBIDDEN_DOMAIN_BYTES = QUICK_ASCII_CHARACTERS.map { |c| c.match?(FORBIDDEN_DOMAIN_CODE_POINT) }.freeze # :nodoc:
    # The values of the hexadecimal digits in any case, by their bytes.
    QUICK_DIGIT_VALUES = Array.new(256) { |byte| "0123456789abcdef".index(byte.chr.downcase) if byte < 0x80 }.freeze # :nodoc:
    # A userinfo with characters in the userinfo percent-encode set.
    QUICK_USERINFO_TO_ENCODE = /[;=]|:.*:/ # :nodoc:
    # A URL with an opaque path.
    QUICK_OPAQUE_URL = %r{\A([A-Za-z][A-Za-z0-9+\-.]*):((?!/)#{QUICK_OPAQUE}*)(?:\?(#{QUICK_QUERY}*))?(?:\#(#{QUICK_FRAGMENT}*))?\z} # :nodoc:
    # A percent-encoded byte, in any case, and the byte it decodes to.
    # Built from each pair of hexadecimal digits with the bytes shared, as
    # the table is built when uri is required.
    PERCENT_DECODING = begin
      digits = "0123456789abcdefABCDEF".chars
      values = digits.map(&:hex)
      bytes = Array.new(256) { |byte| byte.chr.freeze }
      table = {}
      digits.each_with_index do |high, i|
        digits.each_with_index do |low, j|
          table["%#{high}#{low}".freeze] = bytes[values[i] << 4 | values[j]]
        end
      end
      table.freeze
    end # :nodoc:
    # An IPv6 address with every piece in four hexadecimal digits.
    QUICK_FULL_IPV6 = /\A\h{4}(?::\h{4}){7}\z/ # :nodoc:
    # The characters of an IPv6 address that #quick_parse_ipv6 reads.
    QUICK_IPV6_CHARACTERS = /\A[0-9A-Fa-f:.]*\z/ # :nodoc:
    # An IPv6 address with an IPv4 part: four decimal numbers up to 255,
    # without a leading zero.
    QUICK_ZEROS = (0..8).map { |n| Array.new(n, 0).freeze }.freeze # :nodoc:
    # An IPv4-mapped address with an IPv4 address in its serialization.
    QUICK_IPV4_MAPPED = /\A::[Ff]{4}:(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\z/ # :nodoc:
    QUICK_IPV6_WITH_IPV4 = /\A(.*:)(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\z/ # :nodoc:
    # A segment of a path that is a Windows drive letter.
    QUICK_DRIVE_SEGMENT = %r{/[A-Za-z][:|](?:/|\z)} # :nodoc:
    # A path of a file URL that starts with a Windows drive letter.
    QUICK_FILE_DRIVE_PATH = %r{\A/([A-Za-z])[:|](/.*)?\z}m # :nodoc:

    # An IPv6 address in brackets, whose characters #adopt reads in them.
    URL_HOST_IPV6 = /\A\[[0-9A-Fa-f:.]+\]\z/ # :nodoc:

    # The special schemes, by their names in any case that #quick_split
    # has seen.
    QUICK_SPECIAL_SCHEMES = SPECIAL_SCHEMES.keys.flat_map do |scheme|
      # Every case of each letter.
      scheme.chars.map { |c| [c, c.upcase] }.inject([""]) { |names, cases| names.product(cases).map(&:join) }
            .map { |name| [name.freeze, scheme] }
    end.to_h.freeze # :nodoc:
    # The components that the setters of URI::Generic take as they are, as
    # #quick_build_components reads them: the scheme of RFC 3986; a host
    # that #url_host takes as it is, a domain in lowercase, a reg-name
    # without "%" that is not encoded, or an IPv6 address in brackets; the
    # userinfo and the absolute path of RFC 3986; a port of digits; and a
    # query and a fragment that Generic#query= and #fragment= do not
    # encode, without the characters that the URL Standard encodes.
    QUICK_BUILD_SCHEME = /\A[A-Za-z][A-Za-z0-9+\-.]*\z/ # :nodoc:
    QUICK_BUILD_DOMAIN = /\A[a-z0-9_\-]+(?:\.[a-z0-9_\-]+)*\z/ # :nodoc:
    QUICK_BUILD_HOST = /\A(?:[A-Za-z0-9!$&'()*+,\-._~;=]|%\h\h)*\z|\A\[[0-9A-Fa-f:.]+\]\z/ # :nodoc:
    QUICK_BUILD_USERINFO = /\A(?:%\h\h|[!$&-.0-9:;=A-Z_a-z~])*\z/ # :nodoc:
    QUICK_BUILD_PORT = /\A[0-9]*\z/ # :nodoc:
    QUICK_BUILD_PATH = %r{\A/(?:%\h\h|[!$&-.0-9:;=@A-Z_a-z~/])*\z} # :nodoc:
    QUICK_BUILD_QUERY = /\A(?:%\h\h|[!$&(-;=?-_a-~])*\z/ # :nodoc:
    QUICK_BUILD_FRAGMENT = /\A#{QUICK_FRAGMENT}*\z/ # :nodoc:
    # Values that the setters of a URL take as they are: a host of
    # QUICK_REG_NAME, a port of up to five digits, a path without a
    # character that is percent-encoded, nor "\\" or a dot segment, and
    # credentials without one.
    QUICK_SET_HOST = /\A#{QUICK_REG_NAME}+\z/ # :nodoc:
    # A domain of ASCII letters, digits, "_" and "-", and an IPv4 address
    # written as the IPv4 serializer writes it.
    QUICK_SET_DOMAIN = /\A[A-Za-z0-9_\-]+(?:\.[A-Za-z0-9_\-]+)*\.?\z/ # :nodoc:
    QUICK_SET_IPV4 = /\A(?:(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\z/ # :nodoc:
    QUICK_SET_PORT = /\A[0-9]{0,5}\z/ # :nodoc:
    QUICK_SET_PATH = %r{\A(?:/(?!(?:\.|%2[Ee]){1,2}(?:/|\z))(?:%\h\h|[!$&-.0-;=@-Z_a-z~])*)+\z} # :nodoc:
    QUICK_SET_CREDENTIAL = /\A(?:%\h\h|[!$&-.0-9A-Z_a-z~])*\z/ # :nodoc:
    QUICK_SET_USERINFO = /\A(?:%\h\h|[!$&-.0-9A-Z_a-z~])*(?::(?:%\h\h|[!$&-.0-9A-Z_a-z~])*)?\z/ # :nodoc:
    # The classes with setters of their own, by their names.
    QUICK_BUILD_EXCLUDED_CLASSES = %w[URI::File].freeze # :nodoc:
    # The special schemes other than file, by their names in any case
    # that #quick_split has seen.
    QUICK_SCHEMES = (SPECIAL_SCHEMES.keys - ["file"]).map { |scheme| [scheme, scheme] }.to_h.freeze # :nodoc:
    # The default ports of QUICK_SCHEMES, as written.
    QUICK_DEFAULT_PORTS = QUICK_SCHEMES.keys.map { |scheme| [scheme, SPECIAL_SCHEMES[scheme].to_s.freeze] }.to_h.freeze # :nodoc:
    # A path segment that may be a single-dot or double-dot segment.
    QUICK_DOT_SEGMENT = %r{/(?:\.|%2[Ee])} # :nodoc:
    # An IPv6 address in its serialization with "::" for two or more zero
    # pieces and no other zero piece, given that it has at most six ":",
    # so at most six pieces other than zero.
    QUICK_SERIALIZED_IPV6 = /\A(?:(?:[1-9a-f][0-9a-f]{0,3}:)*[1-9a-f][0-9a-f]{0,3})?::(?:[1-9a-f][0-9a-f]{0,3}(?::[1-9a-f][0-9a-f]{0,3})*)?\z/ # :nodoc:
    # An IPv6 address of eight pieces in lowercase without a leading zero,
    # which is in its serialization unless it has QUICK_ZERO_PIECES.
    QUICK_SERIALIZED_EIGHT_IPV6 = /\A(?:(?:[1-9a-f][0-9a-f]{0,3}|0):){7}(?:[1-9a-f][0-9a-f]{0,3}|0)\z/ # :nodoc:
    # Two zero pieces in a row.
    QUICK_ZERO_PIECES = /(?:\A|:)0:0(?::|\z)/ # :nodoc:
    # An uppercase hexadecimal digit.
    QUICK_UPPER_HEX = /[A-F]/ # :nodoc:
    # A reference without a scheme or an authority.
    # A path for #quick_resolved_path: not empty, without a scheme, and not
    # starting with "//".
    QUICK_RESOLVED_PATH = %r{\A(?![A-Za-z][A-Za-z0-9+\-.]*:|//)#{QUICK_PATH}+\z} # :nodoc:
    QUICK_RELATIVE_REFERENCE = %r{\A(#{QUICK_PATH}*)
      (?:\?(#{QUICK_SPECIAL_QUERY}*))?
      (?:\#(#{QUICK_FRAGMENT}*))?\z}x # :nodoc:
    ASCII_DIGIT = /\A[0-9]\z/ # :nodoc:
    ASCII_HEX_DIGIT = /\A[0-9A-Fa-f]\z/ # :nodoc:
    IPV4_NUMBER_DIGITS = {
      8 => /\A[0-7]+\z/,
      10 => /\A[0-9]+\z/,
      16 => /\A[0-9A-Fa-f]+\z/,
    }.freeze # :nodoc:
    LEADING_ZEROS = /\A0+/ # :nodoc:
    # A hexadecimal, an octal or a decimal number of at most 11 digits
    # but leading zeros, captured apart; a hexadecimal or an octal one
    # without any digit but zeros is zero.
    SHORT_IPV4_NUMBER = /\A(?:0[xX]0*([0-9A-Fa-f]{1,11})?|0+([1-7][0-7]{0,10})?|([1-9][0-9]{0,10}))\z/ # :nodoc:
    # 2**32 - 1 has 11 digits in octal, 10 in decimal and 8 in hex.
    IPV4_NUMBER_MAX_DIGITS = 11 # :nodoc:

    MAX_PORT = 2**16 - 1 # :nodoc:
    PORT_MAX_DIGITS = MAX_PORT.to_s.size # :nodoc:

    TRAILING_SPACE = / \z/ # :nodoc:
    SPECIAL_PATH_SEPARATOR = %r{[/\\]} # :nodoc:
    DOUBLE_DOT_SEGMENTS = ["..", ".%2e", "%2e.", "%2e%2e"].freeze # :nodoc:

    NOT_C0_CONTROL_OR_SPACE = /[^\x00-\x20]/ # :nodoc:
    ASCII_TAB_OR_NEWLINE = "\t\n\r" # :nodoc:

    # The URL Standard parses a string of Unicode scalar values.
    def to_utf8(input)
      raise InvalidURIError, "invalid byte sequence: #{input.dump}" unless input.valid_encoding?
      input.encode(Encoding::UTF_8)
    rescue EncodingError
      raise InvalidURIError, "cannot be converted to UTF-8: #{input.dump}"
    end

    # basic URL parser, steps 1-3: strip leading and trailing C0 control
    # or space, then remove all ASCII tab or newline.
    #
    # The ends are found with index/rindex rather than an anchored
    # regexp such as /[\x00-\x20]+\z/, which backtracks quadratically on
    # long inner runs of spaces.
    def preprocess(input)
      first = input.index(NOT_C0_CONTROL_OR_SPACE) or return +""
      last = input.rindex(NOT_C0_CONTROL_OR_SPACE)
      input[first..last].delete(ASCII_TAB_OR_NEWLINE)
    end

    # scheme start state and scheme state. Returns the ASCII-lowercased
    # scheme and the rest of +input+ after the ":", or nil and +input+
    # when there is no scheme.
    def parse_scheme(input)
      scheme = input[SCHEME] or return [nil, input]
      [scheme.chop.downcase, input[scheme.size..-1]]
    end

    # authority state, host state, port state and the path after them.
    # +rest+ starts right after the slashes preceding the authority.
    def parse_authority(url, rest, special)
      authority_end = rest.index(special ? SPECIAL_AUTHORITY_END : AUTHORITY_END) || rest.size
      authority = rest[0, authority_end]
      remainder = rest[authority_end..-1]

      url.username, url.password, host_and_port = split_userinfo(authority)
      host, port = split_host_and_port(host_and_port)
      raise InvalidURIError, "missing host: #{rest.dump}" if host.empty? && (special || port)
      url.host = host.empty? ? host : parse_host(host, special)
      url.port = parse_port(port, url.scheme) if port
      url.path = parse_path(remainder, special)
    end

    # path start state (unless +start+ is false) and path state. Returns
    # the list of path segments, appended to +path+ (the shortened base
    # path of a relative reference). +file+ applies the Windows drive
    # letter rules of file URLs.
    def parse_path(input, special, path = [], file: false, start: true)
      separator = special ? SPECIAL_PATH_SEPARATOR : "/"
      if start
        # path start state: a special URL always has a path, even an
        # empty one; another URL has one only if anything follows the
        # authority.
        return path if input.empty? && !special
        input = input[1..-1] if input.start_with?("/") || (special && input.start_with?("\\"))
      end

      buffers = input.split(separator, -1)
      buffers = [""] if buffers.empty?
      buffers.each_with_index.with_object(path) do |(buffer, i), segments|
        buffer = utf8_percent_encode(buffer, PATH_PERCENT_ENCODE_SET)
        # Whether this segment is ended by the end of the path rather
        # than by a separator.
        last = i == buffers.size - 1
        if double_dot_segment?(buffer)
          shorten(segments, file)
          segments << "" if last
        elsif single_dot_segment?(buffer)
          segments << "" if last
        else
          if file && segments.empty? && windows_drive_letter?(buffer)
            buffer = "#{buffer[0]}:"
          end
          segments << buffer
        end
      end
    end

    # Array#join gives US-ASCII for no segments, which the other
    # components are not.
    def serialize_path(segments)
      return "" if segments.empty?
      segments.map { |segment| "/#{segment}" }.join
    end

    # https://url.spec.whatwg.org/#single-dot-path-segment
    def single_dot_segment?(buffer)
      buffer == "." || buffer.downcase == "%2e"
    end

    # https://url.spec.whatwg.org/#double-dot-path-segment
    def double_dot_segment?(buffer)
      DOUBLE_DOT_SEGMENTS.include?(buffer.downcase)
    end

    # authority state, on "@": the last "@" ends the userinfo, and every
    # earlier one is part of it, as "%40". The first ":" separates the
    # username from the password. Returns the percent-encoded username
    # and password, and the rest.
    def split_userinfo(authority)
      at = authority.rindex("@") or return ["", "", authority]
      host_and_port = authority[at + 1..-1]
      raise InvalidURIError, "missing host after userinfo: #{authority.dump}" if host_and_port.empty?

      username, _, password = authority[0, at].gsub("@", "%40").partition(":")
      [utf8_percent_encode(username, USERINFO_PERCENT_ENCODE_SET),
       utf8_percent_encode(password, USERINFO_PERCENT_ENCODE_SET),
       host_and_port]
    end

    # host state: the first ":" outside "[...]" starts the port.
    def split_host_and_port(host_and_port)
      inside_brackets = false
      host_and_port.each_char.with_index do |c, i|
        case c
        when "[" then inside_brackets = true
        when "]" then inside_brackets = false
        when ":"
          return [host_and_port[0, i], host_and_port[i + 1..-1]] unless inside_brackets
        end
      end
      [host_and_port, nil]
    end

    # port state. +input+ is everything between the ":" and the end of
    # the authority. Returns the port, or nil when it is empty or the
    # scheme's default port.
    #
    # A port with more significant digits than 65535 has is rejected
    # without converting it.
    def parse_port(input, scheme)
      return nil if input.empty?
      raise InvalidURIError, "invalid port: #{input.dump}" unless input.match?(ASCII_DIGITS)

      port = port_number(input)
      raise InvalidURIError, "port out of range: #{input.dump}" if port > MAX_PORT
      port == SPECIAL_SCHEMES[scheme] ? nil : port
    end

    # The number that +digits+, ASCII digits, represent. A number with
    # more significant digits than MAX_PORT is MAX_PORT + 1 instead of
    # being converted.
    def port_number(digits)
      digits = digits.sub(LEADING_ZEROS, "")
      digits.size > PORT_MAX_DIGITS ? MAX_PORT + 1 : digits.to_i
    end

    # host parser
    def parse_host(input, special)
      if input.start_with?("[")
        raise InvalidURIError, "unterminated IPv6 address: #{input.dump}" unless input.end_with?("]")
        return "[#{serialize_ipv6(parse_ipv6(input[1..-2]))}]"
      end
      return parse_opaque_host(input) unless special

      ascii_domain = domain_to_ascii(percent_decode(input))
      raise InvalidURIError, "invalid host: #{input.dump}" unless ascii_domain
      return serialize_ipv4(parse_ipv4(ascii_domain)) if ends_in_a_number?(ascii_domain)
      ascii_domain
    end

    # domain to ASCII (the domain parser) with beStrict false. Returns nil
    # on failure.
    #
    # An ASCII domain is lowercased without Unicode ToASCII, so an "xn--"
    # label in it is not validated.
    def domain_to_ascii(domain)
      result = domain.ascii_only? ? domain.downcase : WHATWG_Parser.idna.to_ascii(domain)
      return nil if result.nil? || result.empty? || result.match?(FORBIDDEN_DOMAIN_CODE_POINT)
      result
    end

    # ends in a number checker
    def ends_in_a_number?(input)
      parts = input.split(".", -1)
      if parts.last.empty?
        return false if parts.size == 1
        parts.pop
      end
      last = parts.last
      return true if last.match?(ASCII_DIGITS)
      !parse_ipv4_number(last).nil?
    end

    # IPv4 parser
    def parse_ipv4(input)
      parts = input.split(".", -1)
      parts.pop if parts.last.empty? && parts.size > 1
      raise InvalidURIError, "invalid IPv4 address: #{input.dump}" if parts.size > 4

      ipv4 = 0
      last = parts.size - 1
      i = 0
      while i < last
        n = parse_ipv4_number(parts[i])
        raise InvalidURIError, "invalid IPv4 address: #{input.dump}" unless n && n <= 255
        ipv4 |= n << (8 * (3 - i))
        i += 1
      end
      n = parse_ipv4_number(parts[last])
      raise InvalidURIError, "invalid IPv4 address: #{input.dump}" unless n && n < 1 << (8 * (4 - last))
      ipv4 | n
    end

    # IPv4 number parser. Returns nil on failure.
    #
    # Any value of 2**32 or more makes the IPv4 parser fail, so a number
    # with more significant digits than 2**32 - 1 has in any radix is
    # returned as 2**32 instead of being converted.
    def parse_ipv4_number(input)
      # A number of at most 11 digits but leading zeros.
      if SHORT_IPV4_NUMBER =~ input
        return $1 ? $1.to_i(16) : $2 ? $2.to_i(8) : $3 ? $3.to_i : 0
      end
      return nil if input.empty?

      radix = 10
      if input.size >= 2 && input.start_with?("0x", "0X")
        input = input[2..-1]
        radix = 16
      elsif input.size >= 2 && input.start_with?("0")
        input = input[1..-1]
        radix = 8
      end
      return 0 if input.empty?
      return nil unless input.match?(IPV4_NUMBER_DIGITS.fetch(radix))

      digits = input.sub(LEADING_ZEROS, "")
      return 2**32 if digits.size > IPV4_NUMBER_MAX_DIGITS
      digits.to_i(radix)
    end

    # IPv6 parser. Follows the standard's algorithm step by step, reading
    # +input+ one code point at a time with +pointer+.
    def parse_ipv6(input)
      failure = -> { raise InvalidURIError, "invalid IPv6 address: #{"[#{input}]".dump}" }
      failure.() unless input.ascii_only?

      address = [0] * 8
      piece_index = 0
      compress = nil
      pointer = 0
      c = -> { input[pointer] }

      if c.() == ":"
        failure.() unless input[pointer + 1] == ":"
        pointer += 2
        piece_index += 1
        compress = piece_index
      end

      while c.()
        failure.() if piece_index == 8

        if c.() == ":"
          failure.() if compress
          pointer += 1
          piece_index += 1
          compress = piece_index
          next
        end

        value = length = 0
        while length < 4 && c.()&.match?(ASCII_HEX_DIGIT)
          value = value * 0x10 + c.().hex
          pointer += 1
          length += 1
        end

        if c.() == "."
          failure.() if length == 0
          pointer -= length
          failure.() if piece_index > 6

          numbers_seen = 0
          while c.()
            ipv4_piece = nil
            if numbers_seen > 0
              failure.() unless c.() == "." && numbers_seen < 4
              pointer += 1
            end
            failure.() unless c.()&.match?(ASCII_DIGIT)
            while c.()&.match?(ASCII_DIGIT)
              number = c.().to_i
              if ipv4_piece.nil?
                ipv4_piece = number
              elsif ipv4_piece == 0
                failure.()
              else
                ipv4_piece = ipv4_piece * 10 + number
              end
              failure.() if ipv4_piece > 255
              pointer += 1
            end
            address[piece_index] = address[piece_index] * 0x100 + ipv4_piece
            numbers_seen += 1
            piece_index += 1 if numbers_seen == 2 || numbers_seen == 4
          end
          failure.() unless numbers_seen == 4
          break
        elsif c.() == ":"
          pointer += 1
          failure.() unless c.()
        elsif c.()
          failure.()
        end

        address[piece_index] = value
        piece_index += 1
      end

      if compress
        swaps = piece_index - compress
        piece_index = 7
        while piece_index != 0 && swaps > 0
          address[piece_index], address[compress + swaps - 1] = address[compress + swaps - 1], address[piece_index]
          piece_index -= 1
          swaps -= 1
        end
      elsif piece_index != 8
        failure.()
      end

      address
    end

    # IPv6 serializer (without the surrounding brackets): the first
    # longest run of two or more zero pieces is written as "::".
    # The first longest run of two or more zero pieces is compressed. The
    # pieces of an address without one are written in one string.
    def serialize_ipv6(address)
      compress = nil
      length = 1
      i = 0
      while i < 8
        if address[i] == 0
          run_end = i + 1
          run_end += 1 while run_end < 8 && address[run_end] == 0
          if run_end - i > length
            compress = i
            length = run_end - i
          end
          i = run_end
        else
          i += 1
        end
      end
      unless compress
        return "#{address[0].to_s(16)}:#{address[1].to_s(16)}:#{address[2].to_s(16)}:#{address[3].to_s(16)}:" \
          "#{address[4].to_s(16)}:#{address[5].to_s(16)}:#{address[6].to_s(16)}:#{address[7].to_s(16)}"
      end

      output = +""
      i = 0
      while i < compress
        output << ":" if i > 0
        output << address[i].to_s(16)
        i += 1
      end
      output << "::"
      i = first = compress + length
      while i < 8
        output << ":" if i > first
        output << address[i].to_s(16)
        i += 1
      end
      output
    end

    # IPv4 serializer
    def serialize_ipv4(address)
      "#{address >> 24}.#{(address >> 16) & 0xFF}.#{(address >> 8) & 0xFF}.#{address & 0xFF}"
    end

    # opaque-host parser
    def parse_opaque_host(input)
      raise InvalidURIError, "invalid host: #{input.dump}" if input.match?(FORBIDDEN_HOST_CODE_POINT)
      utf8_percent_encode(input, C0_CONTROL_PERCENT_ENCODE_SET)
    end

    # percent-decode, then UTF-8 decode without BOM (invalid sequences
    # become U+FFFD).
    def percent_decode(input)
      output = input.b.gsub(PERCENT_ENCODED_BYTE, PERCENT_DECODING).force_encoding(Encoding::UTF_8)
      output.valid_encoding? ? output : output.scrub
    end

    def utf8_percent_encode(input, encode_set)
      return input unless input.match?(encode_set)
      input.gsub(encode_set) { |c| PERCENT_ENCODING[c] || c.unpack("C*").map { |b| format("%%%02X", b) }.join }
    end

    # Generic#merge: resolves +uri+ against +base+, as the URL Standard's
    # basic URL parser does while parsing a reference with a base URL. A
    # relative +base+ is replaced with an absolute URI only, as in
    # Generic#merge.
    def merge(base, uri)
      return uri if own_url?(uri)
      reference = uri.is_a?(URI::Generic) ? uri.to_s : String.try_convert(uri)
      raise ArgumentError, "bad argument (expected URI object or URI string)" unless reference
      return absolute_uri(reference) || raise(BadURIError, "both URI are relative") unless base.absolute?
      build(quick_resolve(base, reference) || to_components(basic_parse(reference, url_record(base))), reference)
    end

    # Whether +uri+ is a URL of this parser, and of the class that this
    # parser makes for its scheme. Its string is parsed into the same URL
    # against any base, so the URL is the result of resolving it. (A URI
    # whose parser is this parser is a URL, as a URI that is not a URL is
    # of URI::RFC3986_PARSER, and a URL of DEFAULT_PARSER keeps whether it
    # is of the class.)
    def own_url?(uri)
      return false unless URI::Generic === uri
      return equal?(DEFAULT_PARSER) if uri.__send__(:url_of_scheme_class?)
      return false unless uri.parser.equal?(self) && of_scheme_class?(uri.class, uri.scheme)
      uri.__send__(:of_scheme_class!) if equal?(DEFAULT_PARSER)
      true
    end

    # Generic#route_from: the shortest reference that resolves to +target+
    # against +base+, or a copy of +target+. The references are, shortest
    # first, the fragment, the query, the path relative to the path of
    # +base+, the path, and the authority with the path. A URL with an
    # opaque path is the base of a fragment only.
    #
    # A URL is parsed from its string into the same URL, so a reference
    # that writes the rest of the string of +target+ after what it keeps of
    # +base+ resolves to +target+ only if +base+ and +target+ have that in
    # common, which is checked on their strings without resolving the
    # reference: the fragment keeps all but the fragment, the query all
    # but the query and the fragment, and the authority, if +target+ has a
    # host, the scheme. A path keeps the authority, so it is resolved only
    # if +base+ and +target+ have the same one, or if it may be read as an
    # authority.
    #
    # The relative path is empty for the path of +base+, which keeps the
    # query of +base+, so its last segment is tried too.
    def route(base, target)
      return target.dup unless base.scheme == target.scheme

      expected = target.to_s
      base_string = base.to_s
      query = target.query
      fragment = target.fragment
      # An empty reference does not resolve against an opaque path.
      if (fragment || !base.opaque) &&
          string_before(base_string, nil, base.fragment) == string_before(expected, nil, fragment)
        return relative_reference(fragment: fragment)
      end
      return target.dup if base.opaque || target.opaque

      if query && string_before(base_string, base.query, base.fragment) == string_before(expected, query, fragment)
        return relative_reference(query: query, fragment: fragment)
      end

      path = target.__send__(:url_path)
      if path.include?("//") ||
          (base.userinfo == target.userinfo && base.host == target.host && base.port == target.port)
        base_path = base.__send__(:url_path)
        # The string of a URL is the part before its path, its path, its
        # query and its fragment. With the same part before the paths, a
        # path is resolved quickly to the components to compare.
        before_path = string_before(expected, query, fragment)
        before_path = nil unless before_path.end_with?(path)
        before_path &&= before_path[0, before_path.size - path.size]
        base_before_path = string_before(base_string, base.query, base.fragment)
        quick = before_path && base_before_path.end_with?(base_path) &&
          base_before_path.size - base_path.size == before_path.size && base_before_path.start_with?(before_path)

        relative_path = relative_path(base_path, path)
        # An empty one is the fragment or the query, which does not resolve
        # to +target+.
        unless relative_path.empty?
          return relative_reference(path: relative_path, query: query, fragment: fragment) if
            (quick && relative_path_resolves?(base, relative_path, path)) ||
            path_resolves_to?(base, relative_path, target, expected, quick)
        end
        if relative_path.empty?
          segment = path[%r{[^/]*\z}]
          segment = "./#{segment}" if segment.empty? || segment.include?(":")
          return relative_reference(path: segment, query: query, fragment: fragment) if
            path_resolves_to?(base, segment, target, expected, quick)
        end
        return relative_reference(path: path, query: query, fragment: fragment) if
          path_resolves_to?(base, path, target, expected, quick)
      end

      port = target.port == SPECIAL_SCHEMES[target.scheme] ? nil : target.port
      reference = relative_reference(userinfo: target.userinfo, host: target.host, port: port,
                                     path: path, query: query, fragment: fragment)
      # Without a host, it is a path.
      return reference if (target.host && "#{target.scheme}:#{reference}" == expected) ||
        resolves_to?(base, reference, expected)
      target.dup
    end

    # Generic#route_from_path: the path that is +dst+ relative to the
    # directory of +src+, without splitting the paths into arrays. The
    # directories that both paths start with are left out, and each other
    # one of +src+ is a "../". A path with a dot segment, such as "/./" or
    # "/x/../", is given as it is.
    def relative_path(src, dst)
      return "" if dst == src
      return dst.dup if (dst.start_with?(".") || dst.include?("/.")) && dst.match?(ROUTE_DOT_SEGMENT)

      # The longest directory of +src+ that +dst+ starts with, and the
      # number of directories of +src+ after it. The last directories are
      # tried one by one, which is quick for most paths, and the others
      # by the length of the start that both paths have, which takes a
      # time of n log n in their length n, not quadratic.
      start = 0
      ups = 0
      slash = src.rindex("/")
      while slash
        if dst.start_with?(src[0, slash + 1])
          start = slash + 1
          break
        end
        ups += 1
        slash = slash.zero? ? nil : src.rindex("/", slash - 1)
        if slash && ups == ROUTE_DIRECTORIES_TRIED
          common = common_start_size(src, dst, slash + 1)
          slash = common.zero? ? nil : src.rindex("/", common - 1)
          start = slash ? slash + 1 : 0
          ups = src.count("/") - (slash ? src[0, start].count("/") : 0)
          break
        end
      end
      rest = dst[start..-1]
      return "../" * ups + rest unless ups.zero?
      return "./" if rest.empty?

      # A first segment with ":" would be read as a scheme.
      slash = rest.index("/")
      (slash ? rest[0, slash] : rest).include?(":") ? "./#{rest}" : rest
    end

    ROUTE_DOT_SEGMENT = %r{(?:\A|/)\.\.?(?:/|\z)} # :nodoc:
    private_constant :ROUTE_DOT_SEGMENT

    # The number of the last directories that #relative_path tries one by
    # one, each in a time linear in the length of the paths.
    ROUTE_DIRECTORIES_TRIED = 32 # :nodoc:
    private_constant :ROUTE_DIRECTORIES_TRIED

    # The length of the start that +a+ and +b+ have in common, up to
    # +limit+, found by halves, so that log +limit+ starts are compared.
    def common_start_size(a, b, limit)
      low = 0
      high = [limit, a.size, b.size].min
      while low < high
        mid = (low + high + 1) / 2
        if b.start_with?(a[0, mid])
          low = mid
        else
          high = mid - 1
        end
      end
      low
    end

    # Whether +path+, with the query and the fragment of +target+, resolves
    # to +target+ against +base+. If the strings of +base+ and +target+ have
    # the same part before their paths, which +quick+ says, the path that
    # #quick_resolved_path gives is compared, as the URL that it resolves to
    # has that part before its path, and the query and the fragment of
    # +target+, which are parsed from its string into themselves.
    def path_resolves_to?(base, path, target, expected, quick)
      if quick && (resolved = quick_resolved_path(base, path))
        return resolved == target.__send__(:url_path)
      end
      resolves_to?(base, relative_reference(path: path, query: target.query, fragment: target.fragment), expected)
    end

    # Whether +relative_path+, which #relative_path gives for +path+ from
    # the path of +base+, is known to resolve to +path+ against +base+ as
    # #quick_resolved_path would resolve it: each "../" removes one of the
    # directories of the path of +base+ after those that the paths share,
    # and +path+ has no dot segment to remove, nor "//".
    def relative_path_resolves?(base, relative_path, path)
      QUICK_SCHEMES.key?(base.scheme) && path.ascii_only? && !path.include?("//") &&
        !path.include?("/.") && !(path.include?("/%2") && path.match?(QUICK_DOT_SEGMENT)) &&
        QUICK_RESOLVED_PATH.match?(relative_path)
    end

    # The path that a reference of +path+ alone resolves to against +base+,
    # as #quick_resolve resolves it, or nil if it does not. A path that
    # starts with "//", or with a scheme, is not resolved.
    def quick_resolved_path(base, path)
      return nil unless QUICK_SCHEMES.key?(base.scheme) && path.ascii_only? && QUICK_RESOLVED_PATH.match?(path)
      return quick_path(path) if path.start_with?("/")

      base_path = base.__send__(:url_path)
      quick_path("#{base_path[0, base_path.rindex("/") + 1]}#{path}")
    end

    # The part of +string+, the string of a URL, before its +query+ and
    # +fragment+, either of which may be nil.
    def string_before(string, query, fragment)
      size = string.size
      size -= fragment.size + 1 if fragment
      size -= query.size + 1 if query
      string[0, size]
    end

    def resolves_to?(base, reference, expected)
      join(base, reference).to_s == expected
    rescue InvalidURIError
      false
    end

    # A relative URI. The URL Standard has no relative URL without a base,
    # so it is bound to URI::RFC3986_PARSER, as a relative URI that
    # URI::Generic.new builds is. The query, which may hold characters
    # that Generic#query= would escape, is set as it is.
    def relative_reference(userinfo: nil, host: nil, port: nil, path: "", query: nil, fragment: nil)
      uri = Generic.allocate
      uri.__send__(:initialize_relative_reference, userinfo, host, port, path, query)
      # Generic#fragment= copies the fragment, as Generic.new sets it.
      uri.fragment = fragment if fragment
      uri
    end

    # Returns +uri+ converted to a URI if it is absolute, or nil if it is
    # a relative reference.
    def absolute_uri(uri)
      return (uri.absolute? ? uri : nil) if uri.is_a?(URI::Generic)

      str = String.try_convert(uri)
      raise ArgumentError, "bad argument (expected URI object or URI string)" unless str
      scheme?(str) ? parse(str) : nil
    end

    def uri_string(uri)
      # A String, which most URIs are given as, is its own #to_str.
      return uri if uri.instance_of?(String)
      uri.to_str
    rescue NoMethodError
      raise InvalidURIError, "bad URI (is not URI?): #{uri.inspect}"
    end

    # Whether +str+ starts with a scheme by the URL Standard.
    def scheme?(str)
      # A string that starts with a scheme starts with it after
      # #preprocess too, which removes no character of it.
      return true if (str.ascii_only? || (str.encoding == Encoding::UTF_8 && str.valid_encoding?)) &&
        QUICK_SCHEME_PREFIX.match?(str)
      return false if without_scheme?(str)
      scheme, = parse_scheme(preprocess(to_utf8(str)))
      !scheme.nil?
    end

    # Whether +str+ is known to start with no scheme without preprocessing
    # it, as QUICK_WITHOUT_SCHEME tells. A string that #to_utf8 may reject
    # is not known.
    def without_scheme?(str)
      (str.ascii_only? || (str.encoding == Encoding::UTF_8 && str.valid_encoding?)) &&
        QUICK_WITHOUT_SCHEME.match?(str)
    end

    # Whether +str+ starts with "/", "?", "#" or ".", as most relative
    # references do, which no scheme starts with, as #without_scheme?
    # tells. The first byte is read first, so that an absolute URL is told
    # quickly not to.
    def reference_start?(str)
      byte = str.getbyte(0)
      (byte == 0x2F || byte == 0x3F || byte == 0x23 || byte == 0x2E) &&
        (str.ascii_only? || (str.encoding == Encoding::UTF_8 && str.valid_encoding?))
    end

    # A URI bound to this parser is returned as it is; a URI that another
    # parser built is parsed, as its string would be.
    def convert_to_uri(uri)
      if uri.is_a?(URI::Generic)
        # A URL of DEFAULT_PARSER known to be of the class of its scheme
        # first, as it is quicker to tell.
        return uri if uri.__send__(:url_of_scheme_class?)
        uri.parser.is_a?(WHATWG_Parser) ? uri : parse(uri.to_s)
      elsif uri = String.try_convert(uri)
        parse(uri)
      else
        raise ArgumentError,
          "bad argument (expected URI object or URI string)"
      end
    end
  end
end
