# frozen_string_literal: true
require 'test/unit'
require 'envutil'
require 'stringio'
require 'uri'

class URI::TestWHATWGParser < Test::Unit::TestCase
  def teardown
    URI.parser = URI::WHATWG_PARSER
  end

  # --- constant / default parser -------------------------------------

  def test_whatwg_parser_is_defined_by_requiring_uri
    assert_kind_of(URI::WHATWG_Parser, URI::WHATWG_PARSER)
  end

  def test_default_parser_is_whatwg
    assert_same(URI::WHATWG_PARSER, URI::DEFAULT_PARSER)
    assert_same(URI::WHATWG_PARSER, URI::PARSER)
    assert_equal(URI::WHATWG_Parser, URI::Parser)
  end

  def test_whatwg_parser_is_ractor_shareable
    omit "Ractor is not available" unless defined?(Ractor)
    assert(Ractor.shareable?(URI::WHATWG_PARSER))
  end

  # Every percent-encoded byte, in any case of its two hexadecimal
  # digits, and the byte it decodes to, as String#gsub takes them.
  def test_percent_decoding_table
    table = URI::WHATWG_Parser::PERCENT_DECODING
    digits = [*"0".."9", *"a".."f", *"A".."F"]
    assert_equal(digits.size**2, table.size)
    digits.each do |high|
      digits.each do |low|
        key = "%#{high}#{low}"
        expected = "#{high}#{low}".hex.chr
        assert_equal([expected, expected.encoding], [table[key], table[key]&.encoding], key)
        assert_predicate(table[key], :frozen?, key)
      end
    end
    ["%", "%0", "%g0", "%0g", "%%0", "%000", "0a"].each { |key| assert_nil(table[key], key) }
    assert_predicate(table, :frozen?)
    assert(Ractor.shareable?(table)) if defined?(Ractor)
  end

  # A class registered with URI.register_scheme for a scheme of a class
  # of URI::WHATWG_PARSER, such as http, is not used either: a URL is of
  # the class of the URL Standard scheme, made by its #initialize.
  def test_class_registered_for_a_scheme_with_a_class_is_not_used
    registered = Class.new(URI::HTTP) do
      def initialize(*)
        super
        @registered = true
      end
    end
    schemes = URI.const_get(:Schemes)
    assert_equal(registered, EnvUtil.suppress_warning { URI.register_scheme("HTTP", registered) })
    begin
      assert_equal(registered, URI.for("http", nil, "h", nil, nil, "/", nil, nil, nil).class)
      [
        -> { URI("http://example.com/") },
        -> { URI.parse("HTTP://example.com/a") },
        -> { URI.join("http://example.com/a", "b") },
        -> { URI("https://example.com/") + "http://example.com/" },
        -> { URI::HTTP.build(host: "example.com") },
        -> { URI::Generic.new("http", nil, "example.com", nil, nil, "/", nil, nil, nil) },
        -> { u = URI("https://example.com/"); u.scheme = "http"; u + "a" },
        -> { Marshal.load(Marshal.dump(URI("http://example.com/"))) },
      ].each_with_index do |make, i|
        uri = make.call
        assert_not_equal(registered, uri.class, i)
        assert_not_include(uri.instance_variables, :@registered, i)
        assert_equal("http", uri.scheme, i)
      end
      assert_equal(URI::HTTP, URI("http://example.com/").class)
      assert_equal(URI::HTTP, (URI("http://example.com/") + URI("http://example.com/b")).class)
      # The classes of the other schemes, which are not registered again.
      {"https" => URI::HTTPS, "ws" => URI::WS, "wss" => URI::WSS, "ftp" => URI::FTP, "file" => URI::File, "foo" => URI::Generic}.each do |scheme, klass|
        assert_equal(klass, URI("#{scheme}://h/a").class, scheme)
        assert_equal(klass, URI("http://h/").merge("#{scheme}://h/b").class, scheme)
      end
      assert_equal(registered, URI::RFC3986_PARSER.parse("http://example.com/").class)
    ensure
      EnvUtil.suppress_warning { URI.register_scheme("HTTP", URI::HTTP) }
    end
    assert_equal(URI::HTTP, schemes.const_get(:HTTP))
  end

  # With uri/http required alone, a file URL, whose class is not loaded, is
  # URI::Generic, and URI::File in the top level is not taken for it.
  def test_class_of_a_scheme_that_is_not_loaded_is_generic
    assert_separately(%w[--disable-gems -W0], <<~'RUBY')
      require "uri/http"
      assert_equal(URI::Generic, URI("file:///a").class)
      assert_equal("file:///a", URI("file:///a").to_s)
      assert_equal(URI::Generic, (URI("http://h/") + "file:///a").class)
      assert_equal(URI::HTTP, URI("http://h/").class)
      assert_equal(URI::Generic, URI::Generic.new("file", nil, "", nil, nil, "/a", nil, nil, nil).class)
    RUBY
  end

  # A file URL whose host is read as "localhost" by the host parser, in
  # any case, has the empty host, as its string has when it is parsed.
  def test_built_file_url_with_localhost_has_the_empty_host
    ["localhost", "LOCALHOST", "LocalHost", "localHOST", "%6Cocalhost", "%4C%4F%43%41%4C%48%4F%53%54",
     "\u{FF4C}ocalhost", "localhost.", "localhos", "localhost1", "a.localhost", "LOCALHOS"].each do |host|
      expected = URI::WHATWG_PARSER.parse("file://#{host}/a").to_s
      # The arguments are checked by RFC 3986, which takes an ASCII host.
      checks = host.ascii_only? ? [false, true] : [false]
      [URI::File, URI::Generic].product(checks) do |klass, arg_check|
        actual = klass.new("file", nil, host, nil, nil, "/a", nil, nil, nil, nil, arg_check).to_s
        assert_equal(expected, actual, "#{klass}.new(file, #{host.dump}, arg_check: #{arg_check})")
      end
    end
    assert_equal("file:///a", URI::File.build(host: "LOCALHOST", path: "/a").to_s)
    assert_equal("http://localhost/a", URI::HTTP.build(host: "LOCALHOST", path: "/a").to_s)
  end

  # A URI of a class whose scheme is another is built as its string is
  # parsed: the default port is that of its scheme, which the string
  # leaves out, not that of its class.
  def test_built_url_has_the_default_port_of_its_scheme
    slow = Class.new(URI::WHATWG_Parser) { private def quick_build_components(*) nil end }.new
    [URI::Generic, URI::HTTP, URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      %w[http https ws wss foo].each do |scheme|
        [nil, 0, 21, 80, 443, 8080, 65535, "80", "443"].each do |port|
          expected = URI::WHATWG_PARSER.split("#{scheme}://h#{":#{port}" if port}/a")
          expected_port = expected[3] ? expected[3].to_i : URI::WHATWG_Parser::SPECIAL_SCHEMES[scheme]
          [nil, slow].each do |parser|
            [false, true].each do |arg_check|
              uri = klass.new(scheme, nil, "h", port, nil, "/a", nil, nil, nil, parser, arg_check)
              message = "#{klass}.new(#{scheme.dump}, port: #{port.inspect}, parser: #{parser.class}, arg_check: #{arg_check})"
              assert_equal("#{scheme}://h#{":#{expected[3]}" if expected[3]}/a", uri.to_s, message)
              assert_equal(expected_port, uri.port, message)
            end
          end
        end
      end
    end
  end

  def test_whatwg_parser_can_be_instantiated_without_arguments
    # URI.parser= calls Parser.new with no arguments.
    assert_kind_of(URI::WHATWG_Parser, URI::WHATWG_Parser.new)
  end

  # --- URI.parser= switching -----------------------------------------

  def test_parser_switch_to_rfc3986
    URI.parser = URI::RFC3986_PARSER

    assert_same(URI::RFC3986_PARSER, URI::PARSER)
    assert_equal(URI::RFC3986_Parser, URI::Parser)
    assert_same(URI::RFC3986_PARSER, URI.parse("http://example.com/").parser)
  end

  def test_parser_switch_does_not_change_default_parser
    URI.parser = URI::RFC3986_PARSER

    assert_same(URI::WHATWG_PARSER, URI::DEFAULT_PARSER)
  end

  def test_parser_switch_back_to_whatwg
    URI.parser = URI::RFC3986_PARSER
    URI.parser = URI::WHATWG_PARSER

    assert_same(URI::WHATWG_PARSER, URI::PARSER)
    assert_equal(URI::WHATWG_Parser, URI::Parser)
    refute defined?(URI::REGEXP)
    refute defined?(URI::PATTERN)
  end

  def test_parser_switch_back_with_default_argument
    URI.parser = URI::RFC3986_PARSER
    URI.parser = URI::RFC2396_PARSER
    URI.send(:parser=)

    assert_same(URI::WHATWG_PARSER, URI::PARSER)
    refute defined?(URI::REGEXP)
  end

  def test_parser_switch_defines_regexp_constants
    URI::WHATWG_PARSER.regexp.each_pair do |name, re|
      assert_same(re, URI.const_get(name, false), name.to_s)
    end
  end

  # --- URI(), URI.parse, URI.split, URI.join by default ----------------

  def test_uri_parse_uses_whatwg_parser_by_default
    assert_same(URI::WHATWG_PARSER, URI.parse("http://example.com/").parser)
    assert_same(URI::WHATWG_PARSER, URI("http://example.com/").parser)
    assert_equal("127.0.0.1", URI("http://0x7f.1/").host)
    assert_equal("http://example.com/b", URI.parse("HTTP://EXAMPLE.com:80/a/../b").to_s)
  end

  # The URL Standard has no relative URL without a base URL, so a
  # relative reference, which has no scheme by the URL Standard, is
  # parsed by RFC3986_PARSER.
  RELATIVE_REFERENCES = ["../d", "d", "/x", "?q=1", "#top", "//other.com/", "example.com", ""].freeze

  def test_uri_parse_of_relative_reference_is_rfc3986_by_default
    RELATIVE_REFERENCES.each do |reference|
      [URI(reference), URI.parse(reference)].each do |uri|
        assert_instance_of(URI::Generic, uri, reference.dump)
        assert_predicate(uri, :relative?, reference.dump)
        assert_same(URI::RFC3986_PARSER, uri.parser, reference.dump)
        assert_equal(reference, uri.to_s)
        assert_equal(URI::RFC3986_PARSER.parse(reference), uri, reference.dump)
      end
      assert_equal(URI::RFC3986_PARSER.split(reference), URI.split(reference), reference.dump)
    end
  end

  def test_uri_parse_of_network_path_reference_by_default
    # Net::HTTP removes the port from a Host header with it.
    assert_equal("example.com", URI.parse("//example.com:8080").host)
    assert_equal("[::1]", URI.parse("//[::1]:8080").host)
  end

  def test_relative_reference_is_resolved_by_url_standard_by_default
    # open-uri resolves a relative Location against the URL.
    assert_equal(URI("http://h/c"), URI("http://h/a/b").merge(URI.parse("/c")))
    assert_equal(URI("http://127.0.0.1/"), URI("http://h/a/b").merge(URI.parse("//0x7f.1/")))
  end

  def test_uri_parse_finds_the_scheme_by_url_standard_by_default
    # Leading C0 controls and spaces are removed before the scheme.
    assert_same(URI::WHATWG_PARSER, URI(" \thttp://h/").parser)
    # Without a scheme, the string is parsed by RFC3986_PARSER as given.
    assert_raise(URI::InvalidURIError) { URI(" /x") }
    assert_raise(URI::InvalidURIError) { URI("/a b") }
    assert_raise(URI::InvalidURIError) { URI.split(" /x") }
  end

  def test_uri_parse_boundary_of_scheme_by_default
    # A scheme alone is a URL with an opaque path, except for a special
    # scheme, which needs a host.
    assert_equal("a:", URI("a:").to_s)
    assert_raise(URI::InvalidURIError) { URI("http:") }
    # A scheme starts with an ASCII letter.
    assert_raise(URI::InvalidURIError) { URI("1a:b") }
  end

  def test_uri_split_uses_whatwg_parser_by_default
    assert_equal(["http", nil, "127.0.0.1", nil, nil, "/", nil, nil, nil], URI.split("http://0x7f.1/"))
  end

  def test_uri_join_uses_whatwg_parser_by_default
    assert_equal("http://example.com/a/c", URI.join("http://example.com/a/b/", "../c").to_s)
    assert_equal("127.0.0.1", URI.join("http://example.com/", "//0x7f.1/").host)
  end

  def test_uri_join_with_relative_reference_first_by_default
    # As in URI::Generic#merge of a relative URI.
    uri = URI.join("../c")
    assert_equal(URI::RFC3986_PARSER.parse("../c"), uri)
    uri = URI.join("../c", "HTTP://EXAMPLE.com/x")
    assert_equal(URI("http://example.com/x"), uri)
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_raise(URI::BadURIError) { URI.join("../c", "d") }
    assert_raise(URI::BadURIError) { URI.join("", "") }
  end

  # --- regexp --------------------------------------------------------

  def test_regexp_has_keys_used_by_generic_setters
    %i[SCHEME USERINFO HOST PORT ABS_PATH REL_PATH QUERY FRAGMENT OPAQUE].each do |key|
      assert_kind_of(Regexp, URI::WHATWG_PARSER.regexp[key], key.to_s)
    end
  end

  # --- split / parse / join ------------------------------------------

  def test_split_returns_nine_components
    assert_equal(
      ["http", nil, "example.com", nil, nil, "/", nil, nil, nil],
      URI::WHATWG_PARSER.split("http://example.com/")
    )
  end

  def test_split_rejects_non_string
    assert_raise(URI::InvalidURIError) { URI::WHATWG_PARSER.split(nil) }
    assert_raise(URI::InvalidURIError) { URI::WHATWG_PARSER.split(1) }
  end

  def test_split_accepts_object_responding_to_to_str
    str = Object.new
    def str.to_str; "http://example.com/"; end
    assert_equal("example.com", URI::WHATWG_PARSER.split(str)[2])
  end

  SPLIT_INPUTS = [
    "http://h", "http://h/", "HTTP://H/", "http:h", "https://u:p@www.example.com:8080/a/b?q#f", "http://0x7f.1/",
    "http://\u{65E5}\u{672C}\u{8A9E}.jp/a", "http://[::1]/", "http://h/a/../b", "http://h/?#", "file:///a", "file://h/a",
    "foo://h/a", "foo:/a", "foo:", "mailto:a@b", "urn:a:b", "ftp://h/a;type=i", "ws://h/a?b", "wss://h",
    "javascript:alert(1)", "data:,x", "a/b", "/a", "", "?q", "#f", "//h/a",
  ]

  # Only the components of a URL object are frozen, as it changes only
  # through its setters. The components of #split are the caller's, as
  # with URI::RFC3986_PARSER.
  def test_split_components_are_not_frozen
    [URI::WHATWG_PARSER, URI].each do |splitter|
      SPLIT_INPUTS.each do |str|
        input = str.dup
        components = splitter.split(input)
        strings = components.grep(String)
        assert_equal([], strings.select(&:frozen?), "#{splitter} #{str}")
        assert_equal([], strings.select { |c| c.equal?(input) }, "#{splitter} #{str}")
        strings.each { |c| c << "x" }
        assert_equal(str, input, "#{splitter} #{str}")
        assert_equal(components.map { |c| c.is_a?(String) ? c.chomp("x") : c }, splitter.split(str), "#{splitter} #{str}")
      end
    end
  end

  def test_split_of_a_frozen_string
    assert_equal(["http", nil, "h", nil, nil, "/", nil, nil, nil], URI::WHATWG_PARSER.split("http://h".freeze))
    assert_equal([], URI::WHATWG_PARSER.split("http://h".freeze).grep(String).select(&:frozen?))
  end

  def test_parse_after_split_is_frozen
    URI::WHATWG_PARSER.split("http://h")
    uri = URI::WHATWG_PARSER.parse("http://h")
    assert_predicate(uri.scheme, :frozen?)
    assert_predicate(uri.path, :frozen?)
  end

  def test_parse_returns_scheme_class_bound_to_whatwg_parser
    uri = URI::WHATWG_PARSER.parse("http://example.com/")

    assert_kind_of(URI::HTTP, uri)
    assert_equal("http://example.com/", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
  end

  def test_join_with_single_argument
    uri = URI::WHATWG_PARSER.join("http://example.com/")

    assert_equal("http://example.com/", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
  end

  def test_join_with_absolute_second_argument
    assert_equal(
      "http://b.example/y",
      URI::WHATWG_PARSER.join("http://a.example/x", "http://b.example/y").to_s
    )
  end

  def test_join_does_not_share_strings_with_the_base
    base = URI::WHATWG_PARSER.parse("http://u:p@h/a?q#f")
    joined = URI::WHATWG_PARSER.join(base, "#g")
    %i[scheme user password host path query].each do |component|
      value = base.public_send(component)
      value << "x" unless value.frozen?
    end
    assert_equal("http://u:p@h/a?q#g", joined.to_s)
  end

  def test_join_returns_given_uri_object_unchanged
    uri = URI::WHATWG_PARSER.parse("http://example.com/")

    assert_same(uri, URI::WHATWG_PARSER.join(uri))
  end

  # A URI that another parser built is parsed by the URL Standard, as
  # its string would be.
  def test_join_with_single_rfc3986_uri
    rfc3986 = URI::RFC3986_PARSER.parse("HTTP://A/b/../c")
    uri = URI::WHATWG_PARSER.join(rfc3986)

    assert_equal("http://a/c", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal(URI::WHATWG_PARSER.parse("http://a/c"), uri)
    uri.host = "\u{E9}"
    assert_equal("http://xn--9ca/c", uri.to_s)
    assert_equal("http://A/b/../c", rfc3986.to_s)
  end

  def test_join_with_single_relative_rfc3986_uri
    assert_equal(URI::RFC3986_PARSER.parse("/a"), URI::WHATWG_PARSER.join(URI::RFC3986_PARSER.parse("/a")))
  end

  def test_join_with_rfc3986_uris
    uri = URI::WHATWG_PARSER.join(URI::RFC3986_PARSER.parse("HTTP://A/b/"), URI::RFC3986_PARSER.parse("../c"))
    assert_equal("http://a/c", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
  end

  # A URL is parsed from its string into the same URL against any base,
  # so a URL of the parser is given back by merging it, as an absolute
  # URI is by the merge of RFC 3986.
  MERGED_URLS = [
    "http://x/y?z#w", "https://x/", "http://u:p@a:8080/b?q#f", "http://a/?#",
    "http://[::1]:81/", "http://0x7f.1/", "HTTP://EXAMPLE.COM/%7e",
    "http://\u{65E5}\u{672C}.jp/", "file:///c:/a", "file://h/a", "ftp://h/a;type=i",
    "ws://x/", "wss://x:1/", "foo:bar", "foo:", "foo://h/p", "foo://", "foo:/.//p",
    "mailto:a@b", "web+demo:/..//p", "sc:a%20#f",
  ].freeze

  MERGE_BASES = ["http://u:p@a:8080/b?q#f", "file:///a/b", "foo://h/p", "foo:bar"].freeze

  def merged(uri)
    [uri.class, uri.to_s, uri.__send__(:component_ary), uri.parser, uri.port]
  end

  def test_merge_url_gives_it_back
    MERGE_BASES.each do |b|
      base = URI::WHATWG_PARSER.parse(b)
      MERGED_URLS.each do |s|
        url = URI::WHATWG_PARSER.parse(s)
        assert_same(url, base + url, "#{b} + #{s}")
        assert_same(url, base.merge(url), "#{b}.merge(#{s})")
        assert_same(url, URI::WHATWG_PARSER.join(base, url), "join(#{b}, #{s})")
        assert_same(url, URI::WHATWG_PARSER.join(b, url), "join(#{b.dump}, #{s})")
        assert_same(url, URI.join(b, "#x", url), "URI.join(#{b.dump}, \"#x\", #{s})")
        assert_equal(merged(URI::WHATWG_PARSER.join(base, s)), merged(url), "#{b} + #{s.dump}")
      end
    end
  end

  # A URL changed by its setters is parsed from its string into the same
  # URL too, as the serializer of the URL Standard writes "/." before a
  # path that would be read as an authority.
  def test_merge_url_changed_by_setters_gives_it_back
    base = URI::WHATWG_PARSER.parse("http://a/b")
    [
      ["web+demo:/a", :path=, "//p"],
      ["web+demo:/a", :path=, "/..//p"],
      ["sc:a #f", :fragment=, nil],
      ["sc:a ?q", :query=, nil],
      ["http://a/b", :host=, "\u{E9}"],
      ["http://a/b", :port=, "80"],
      ["foo://h/p", :scheme=, "bar"],
      ["http://a/b", :userinfo=, "u:p:q"],
      ["http://a/b", :path=, "c d/../e"],
      ["http://a/b", :query=, "a b"],
      ["foo://h/p", :host=, ""],
    ].each do |s, setter, value|
      url = URI::WHATWG_PARSER.parse(s)
      url.public_send(setter, value)
      expected = merged(URI::WHATWG_PARSER.join(base, url.to_s))
      assert_same(url, base + url, "#{s} #{setter} #{value.inspect}")
      assert_equal(expected, merged(url), "#{s} #{setter} #{value.inspect}")
    end
  end

  # Only a URL of the parser and of the class that the parser makes for
  # its scheme is the URL that its string is parsed into.
  def test_merge_other_uri_parses_its_string
    base = URI::WHATWG_PARSER.parse("http://a/b")
    other_parser = Class.new(URI::WHATWG_Parser).new
    [
      URI::RFC3986_PARSER.parse("HTTP://X/a/../b"),
      URI::RFC3986_PARSER.parse("foo:bar"),
      URI::Generic.new("http", nil, "x", nil, nil, "/y", nil, nil, nil),
      URI::Generic.new("ftp", nil, "x", nil, nil, "/y", nil, nil, nil),
      other_parser.parse("http://x/y"),
      URI::WHATWG_PARSER.parse("http://x/y").tap { |u| u.scheme = "https" },
    ].each do |uri|
      string = uri.to_s
      expected = merged(URI::WHATWG_PARSER.join(base, string))
      [base + uri, URI::WHATWG_PARSER.join(base, uri)].each do |result|
        assert_not_same(uri, result, string)
        assert_equal(expected, merged(result), string)
      end
      assert_equal(string, uri.to_s)
    end
  end

  # A URL of DEFAULT_PARSER keeps true for its parser when it is known to
  # be of the class that the parser makes for its scheme, so that #merge
  # tells quickly whether its string is parsed into it. A parsed URL is
  # known to be. The class of another is checked when it is merged, and
  # kept if it is of the class, unless it is frozen. Both are copied by
  # #dup and Marshal. Either keeps false in @parser.
  def test_url_keeps_whether_it_is_known_to_be_of_the_class_of_its_scheme
    set_scheme = ->(s, *schemes) { URI(s).tap { |u| schemes.each { |scheme| u.scheme = scheme } } }
    {
      "parsed" => [URI("http://a/"), true, true],
      "parsed foo" => [URI("foo:bar"), true, true],
      "parsed ftp" => [URI("ftp://a/b;type=i"), true, true],
      "parsed file" => [URI("file:///a"), true, true],
      "joined" => [URI.join("http://a/", "b"), true, true],
      "HTTP.build" => [URI::HTTP.build(host: "a"), false, true],
      "HTTPS.build" => [URI::HTTPS.build(host: "a"), false, true],
      "Generic.build foo" => [URI::Generic.build(scheme: "foo", host: "a"), false, true],
      "Generic.new http" => [URI::Generic.new("http", nil, "a", nil, nil, "/", nil, nil, nil), false, false],
      "Generic.new ftp" => [URI::Generic.new("ftp", nil, "a", nil, nil, "/", nil, nil, nil), false, false],
      "Generic.new file" => [URI::Generic.new("file", nil, "", nil, nil, "/a", nil, nil, nil), false, false],
      "HTTP.new https" => [URI::HTTP.new("https", nil, "a", nil, nil, "/", nil, nil, nil), false, false],
      "HTTP.new foo" => [URI::HTTP.new("foo", nil, "a", nil, nil, "/", nil, nil, nil), false, false],
      "HTTP.new HTTP" => [URI::HTTP.new("HTTP", nil, "a", nil, nil, "/", nil, nil, nil), false, true],
      "http to https" => [set_scheme.("http://a/", "https"), false, false],
      "http to HTTPS:" => [set_scheme.("http://a/", "HTTPS:"), false, false],
      "http to https to http" => [set_scheme.("http://a/", "https", "http"), false, true],
      "http to file" => [set_scheme.("http://a/", "file"), false, false],
      "http to ws" => [set_scheme.("http://a/", "ws"), false, false],
      "ws to http" => [set_scheme.("ws://a/", "http"), false, false],
      "foo to bar" => [set_scheme.("foo://a/", "bar"), false, true],
      "http to foo, ignored" => [set_scheme.("http://a/", "foo"), true, true],
      "http to http" => [set_scheme.("http://a/", "http"), true, true],
      "http to HTTP" => [set_scheme.("http://a/", "HTTP"), true, true],
    }.each do |label, (uri, known, of_class)|
      [uri.dup, Marshal.load(Marshal.dump(uri)), uri.dup.freeze, uri].each do |u|
        assert_false(u.instance_variable_get(:@parser), label)
        assert_equal(known, u.__send__(:url_of_scheme_class?), label)
        assert_same(URI::WHATWG_PARSER, u.parser, label)
        assert_true(u.__send__(:whatwg_url?), label)
        expected = merged(URI::WHATWG_PARSER.join("http://b/", u.to_s))
        2.times do
          merged = URI("http://b/") + u
          assert_equal(of_class, u.equal?(merged), label)
          assert_equal(expected, merged(merged), label)
          assert_equal(known || (of_class && !u.frozen?), u.__send__(:url_of_scheme_class?), label)
          assert_false(u.instance_variable_get(:@parser), label)
        end
      end
    end
  end

  # A URL that is not of the class of its scheme is merged by parsing its
  # string, into a URL of the class, also as the base.
  def test_merge_url_of_another_class
    url = URI::Generic.new("http", nil, "a", nil, nil, "/b", nil, nil, nil)
    [url + "c", url + URI("http://x/y"), url + url, url.merge("#f")].each do |result|
      assert_instance_of(URI::HTTP, result)
      assert_true(result.__send__(:url_of_scheme_class?))
      assert_false(result.instance_variable_get(:@parser))
    end
    assert_not_same(url, URI::Generic.new("foo", nil, "a", nil, nil, "/b", nil, nil, nil) + url)
  end

  def test_merge_url_into_relative_uri_gives_it_back
    url = URI::WHATWG_PARSER.parse("http://x/y")
    assert_same(url, URI::WHATWG_PARSER.join(URI::RFC3986_PARSER.parse("a"), url))
    assert_same(url, URI::RFC3986_PARSER.parse("a").merge(url))
  end

  # --- convert_to_uri (used by Generic#merge / #route_to) ------------

  def test_convert_to_uri_returns_uri_as_is
    uri = URI::WHATWG_PARSER.parse("http://example.com/")

    assert_same(uri, URI::WHATWG_PARSER.__send__(:convert_to_uri, uri))
  end

  def test_convert_to_uri_parses_uri_of_another_parser
    rfc3986 = URI::RFC3986_PARSER.parse("HTTP://A/b/../c")
    uri = URI::WHATWG_PARSER.__send__(:convert_to_uri, rfc3986)

    assert_equal("http://a/c", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
  end

  def test_convert_to_uri_parses_relative_uri_of_another_parser
    # The relative URI that Generic#route_to returns is of RFC3986_PARSER,
    # which parses it again.
    uri = URI::WHATWG_PARSER.parse("http://h/a/b").route_to("http://h/a/c")
    converted = URI::WHATWG_PARSER.__send__(:convert_to_uri, uri)

    assert_equal(uri, converted)
    assert_same(URI::RFC3986_PARSER, converted.parser)
  end

  def test_convert_to_uri_parses_string
    uri = URI::WHATWG_PARSER.__send__(:convert_to_uri, "http://example.com/")

    assert_equal("http://example.com/", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
  end

  def test_convert_to_uri_rejects_other_objects
    assert_raise(ArgumentError) { URI::WHATWG_PARSER.__send__(:convert_to_uri, nil) }
    assert_raise(ArgumentError) { URI::WHATWG_PARSER.__send__(:convert_to_uri, 1) }
  end

  # --- Generic#merge of a relative URI -------------------------------

  # Generic#route_to returns a relative URI, which the URL Standard does
  # not have, so it is bound to RFC3986_PARSER. Merging into it is that
  # of an RFC 3986 URI: an absolute URI is returned, and a relative
  # reference raises BadURIError.
  def relative_whatwg_uri
    uri = URI::WHATWG_PARSER.parse("http://h/a/b").route_to("http://h/a/c")
    assert_predicate(uri, :relative?)
    assert_same(URI::RFC3986_PARSER, uri.parser)
    uri
  end

  def test_route_to_returns_a_relative_uri_of_rfc3986
    base = URI("http://h/a/b?q")
    ["http://h/a/c", "http://h/a/b?r", "http://h/a/b?q#f", "http://h/x/../y", "http://g/a", "http://u@h/a"].each do |target|
      route = base.route_to(target)
      assert_same(URI::RFC3986_PARSER, route.parser, target)
      assert_instance_of(URI::Generic, route, target)
      # It is resolved by the URL Standard against a URL.
      assert_equal(URI(target), base.merge(route), target)
      assert_equal(URI(target), base.merge(route.to_s), target)
      assert_equal(route, URI::RFC3986_PARSER.parse(route.to_s), target)
    end
  end

  def test_route_from_returns_a_relative_uri_of_rfc3986
    route = URI("http://h/a/c").route_from("http://h/a/b")
    assert_equal("c", route.to_s)
    assert_same(URI::RFC3986_PARSER, route.parser)
  end

  def test_route_to_a_url_with_another_scheme_is_the_url
    # No relative reference changes the scheme, so the route is the URL.
    target = URI("https://h/a")
    route = URI("http://h/a").route_to(target)
    assert_equal(target, route)
    assert_same(URI::WHATWG_PARSER, route.parser)
  end

  def test_merge_relative_reference_into_relative_uri
    ["x", "", "#f", "?q", "/x", "//h/x", "../x"].each do |reference|
      assert_raise(URI::BadURIError, reference.dump) { relative_whatwg_uri.merge(reference) }
    end
  end

  def test_merge_relative_uri_object_into_relative_uri
    assert_raise(URI::BadURIError) { relative_whatwg_uri.merge(relative_whatwg_uri) }
  end

  def test_merge_absolute_string_into_relative_uri
    # The string is parsed by URI.parser, as URI.join parses it.
    uri = relative_whatwg_uri.merge("HTTP://H/x")
    assert_equal(URI("http://h/x"), uri)
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal(URI("http://h/x"), relative_whatwg_uri.merge(" \thttp://h/x "))
  end

  def test_merge_absolute_string_into_relative_uri_is_as_join
    ["/a", "a", "", "?q", "#f", "//g/a"].each do |base|
      uri = URI(base)
      assert_same(URI::RFC3986_PARSER, uri.parser, base)
      assert_equal(URI.join(base, "http://0x7f.1/"), uri + "http://0x7f.1/", base)
      assert_equal(uri + URI("http://0x7f.1/"), uri + "http://0x7f.1/", base)
      assert_equal("http://127.0.0.1/", (uri + "http://0x7f.1/").to_s, base)
    end
  end

  def test_merge_string_into_relative_uri_follows_uri_parser
    URI.parser = URI::RFC3986_PARSER
    uri = URI("/a") + "http://0x7f.1/"
    assert_equal("http://0x7f.1/", uri.to_s)
    assert_same(URI::RFC3986_PARSER, uri.parser)
  ensure
    URI.parser = URI::DEFAULT_PARSER
  end

  def test_merge_relative_string_into_relative_uri_still_raises
    # The relative reference parsed by URI.parser is still relative.
    ["x", "/x", "//h/x", "?q", "#f", ""].each do |reference|
      assert_raise(URI::BadURIError, reference.dump) { URI("/a") + reference }
    end
  end

  def test_merge_absolute_uri_object_into_relative_uri
    absolute = URI::WHATWG_PARSER.parse("http://h/x")
    assert_same(absolute, relative_whatwg_uri.merge(absolute))
  end

  def test_merge_invalid_absolute_string_into_relative_uri
    assert_raise(URI::InvalidURIError) { relative_whatwg_uri.merge("http://[/") }
  end

  def test_merge_other_object_into_relative_uri
    assert_raise(ArgumentError) { relative_whatwg_uri.merge(1) }
    assert_raise(ArgumentError) { relative_whatwg_uri.merge(nil) }
  end

  def test_plus_relative_reference_into_relative_uri
    assert_raise(URI::BadURIError) { relative_whatwg_uri + "x" }
  end

  # --- Generic#route_to / #route_from with a relative URI ------------

  # As for RFC 3986 URIs, a route needs two absolute URIs, and a relative
  # one raises BadURIError.
  def test_route_to_relative_reference
    uri = URI::WHATWG_PARSER.parse("http://h/a")
    ["x", "", "#f", "?q", "/x", "//h/x"].each do |reference|
      error = assert_raise(URI::BadURIError, reference.dump) { uri.route_to(reference) }
      assert_equal("relative URI: #{reference}", error.message)
    end
  end

  def test_route_from_relative_reference
    uri = URI::WHATWG_PARSER.parse("http://h/a")
    ["x", "", "#f", "?q", "/x", "//h/x"].each do |reference|
      assert_raise(URI::BadURIError, reference.dump) { uri.route_from(reference) }
    end
  end

  def test_route_to_and_from_relative_uri_object
    uri = URI::WHATWG_PARSER.parse("http://h/a")
    assert_raise(URI::BadURIError) { uri.route_to(relative_whatwg_uri) }
    assert_raise(URI::BadURIError) { uri.route_from(relative_whatwg_uri) }
  end

  def test_route_of_relative_uri
    assert_raise(URI::BadURIError) { relative_whatwg_uri.route_to("http://h/a") }
    assert_raise(URI::BadURIError) { relative_whatwg_uri.route_from("http://h/a") }
    assert_raise(URI::BadURIError) { relative_whatwg_uri.route_to("x") }
    assert_raise(URI::BadURIError) { relative_whatwg_uri.route_from("x") }
  end

  def test_route_to_and_from_absolute_string
    uri = URI::WHATWG_PARSER.parse("http://h/a/b")
    assert_equal("c", uri.route_to("http://h/a/c").to_s)
    assert_equal("c", uri.route_to(" HTTP://H/a/c ").to_s)
    assert_equal("b", uri.route_from("http://h/a/c").to_s)
  end

  def test_route_to_and_from_invalid_absolute_string
    uri = URI::WHATWG_PARSER.parse("http://h/a")
    assert_raise(URI::InvalidURIError) { uri.route_to("http://[/") }
    assert_raise(URI::InvalidURIError) { uri.route_from("http://[/") }
  end

  def test_route_to_and_from_other_object
    uri = URI::WHATWG_PARSER.parse("http://h/a")
    assert_raise(ArgumentError) { uri.route_to(1) }
    assert_raise(ArgumentError) { uri.route_from(nil) }
  end

  def test_minus_relative_reference
    assert_raise(URI::BadURIError) { URI::WHATWG_PARSER.parse("http://h/a") - "x" }
  end

  # --- Generic#route_to / #route_from between URLs -------------------

  # The route from +base+ to +target+ is the shortest reference that
  # resolves to +target+ against +base+ by the URL Standard.
  def assert_route(expected, base, target)
    base_uri = URI::WHATWG_PARSER.parse(base)
    target_uri = URI::WHATWG_PARSER.parse(target)
    route = base_uri.route_to(target)
    message = "#{base} -> #{target}"
    assert_equal(expected, route.to_s, message)
    assert_equal(target_uri.to_s, (base_uri + route).to_s, message)
    assert_equal(expected, target_uri.route_from(base).to_s, message)
    assert_equal(expected, (target_uri - base_uri).to_s, message)
  end

  def test_route_to_the_same_url
    assert_route("", "http://a/b", "http://a/b")
    assert_route("", "http://a/b?q", "http://a/b?q")
    assert_route("#f", "http://a/b#f", "http://a/b#f")
  end

  def test_route_to_a_fragment
    assert_route("#f", "http://a/b", "http://a/b#f")
    assert_route("", "http://a/b#f", "http://a/b")
    assert_route("#", "http://a/b", "http://a/b#")
  end

  def test_route_to_a_query
    assert_route("?r", "http://a/b?q", "http://a/b?r")
    assert_route("?r#f", "http://a/b", "http://a/b?r#f")
    assert_route("?", "http://a/b", "http://a/b?")
    assert_route("?%27%zz{|}", "http://a/b", "http://a/b?'%zz{|}")
    assert_route("?'%zz{|}", "foo://a/b", "foo://a/b?'%zz{|}")
  end

  def test_route_to_a_url_without_the_query_of_the_base
    assert_route("c", "http://a/b/c?x", "http://a/b/c")
    assert_route("./", "http://a/b/?x", "http://a/b/")
    assert_route("./a:b", "http://a/a:b?x", "http://a/a:b")
  end

  def test_route_to_a_path
    assert_route("d", "http://a/b/c", "http://a/b/d")
    assert_route("../x", "http://a/b/c", "http://a/x")
    assert_route("c/d", "http://a/b/", "http://a/b/c/d")
    assert_route("d?q#f", "http://a/b/c", "http://a/b/d?q#f")
    assert_route("./a:b", "http://a/", "http://a/a:b")
  end

  def test_route_to_a_path_with_empty_segments
    assert_route("//a//x", "http://a/", "http://a//x")
    assert_route("x//y", "http://a/b/", "http://a/b/x//y")
  end

  def test_route_to_another_authority
    assert_route("//b/c", "http://a/c", "http://b/c")
    assert_route("//a/", "http://u@a/", "http://a/")
    assert_route("//u:p@a/", "http://a/", "http://u:p@a/")
    assert_route("//a/", "http://a:81/", "http://a/")
    assert_route("//a:81/x", "http://a/", "http://a:81/x")
  end

  def test_route_to_another_scheme
    assert_route("https://a/b", "http://a/b", "https://a/b")
    assert_route("foo://a/b", "http://a/b", "foo://a/b")
  end

  def test_route_to_a_non_special_url_with_an_empty_path
    assert_route("//h", "foo://h/a", "foo://h")
    assert_route("/", "foo://h", "foo://h/")
    assert_route("?q", "foo://h", "foo://h?q")
  end

  def test_route_between_hostless_urls
    assert_route("c", "foo:/a/b", "foo:/a/c")
    assert_route("/.//b", "foo:/a", "foo:/.//b")
  end

  def test_route_between_opaque_paths
    assert_route("mailto:a?y", "mailto:a?x", "mailto:a?y")
    assert_route("mailto:b", "mailto:a", "mailto:b")
    assert_route("#f", "mailto:a", "mailto:a#f")
    # Only a fragment resolves against an opaque path.
    assert_route("mailto:a", "mailto:a#f", "mailto:a")
  end

  def test_route_between_file_urls
    assert_route("b", "file:///C:/a", "file:///C:/b")
    assert_route("//h/a", "file:///a", "file://h/a")
  end

  def test_route_to_another_scheme_is_an_absolute_url
    route = URI::WHATWG_PARSER.parse("http://a/b").route_to("https://a/b")
    assert_predicate(route, :absolute?)
    route.host = "\u{E9}"
    assert_equal("https://xn--9ca/b", route.to_s)
  end

  def test_route_to_an_rfc3986_uri
    route = URI::WHATWG_PARSER.parse("http://a/b/c").route_to(URI::RFC3986_PARSER.parse("HTTP://A/b/d"))
    assert_equal("d", route.to_s)
  end

  # The route as WHATWG_Parser found it by resolving each of the
  # candidates against the base, which the route is compared with.
  def resolved_route(base, target)
    parser = URI::WHATWG_PARSER
    expected = target.to_s
    candidates = []
    if base.scheme == target.scheme
      query = target.query
      fragment = target.fragment
      candidates << parser.__send__(:relative_reference, fragment: fragment)
      unless base.opaque || target.opaque
        candidates << parser.__send__(:relative_reference, query: query, fragment: fragment) if query
        path = target.__send__(:url_path)
        relative_path = target.__send__(:route_from_path, base.__send__(:url_path), path)
        candidates << parser.__send__(:relative_reference, path: relative_path, query: query, fragment: fragment)
        if relative_path.empty?
          segment = path[%r{[^/]*\z}]
          segment = "./#{segment}" if segment.empty? || segment.include?(":")
          candidates << parser.__send__(:relative_reference, path: segment, query: query, fragment: fragment)
        end
        candidates << parser.__send__(:relative_reference, path: path, query: query, fragment: fragment)
        port = target.port == URI::WHATWG_Parser::SPECIAL_SCHEMES[target.scheme] ? nil : target.port
        candidates << parser.__send__(:relative_reference, userinfo: target.userinfo, host: target.host, port: port,
                                      path: path, query: query, fragment: fragment)
      end
    end
    candidates.find do |reference|
      begin
        parser.join(base, reference).to_s == expected
      rescue URI::InvalidURIError
        false
      end
    end || target.dup
  end

  ROUTED_URLS = [
    "http://a/b/c", "http://a/b/c?q", "http://a/b/c#f", "http://a/b/c?q#f", "http://a/b/c?#",
    "http://a/b/d", "http://a/b/", "http://a/b/c/d", "http://a/", "http://a", "http://a/x",
    "http://a//x", "http://a/b//x", "http://a/b/a:b", "http://a/b/c?r", "http://a/b/c?q#g",
    "http://u@a/b/c", "http://u:p@a/b/c", "http://:p@a/b/c", "http://a:81/b/c", "http://a:80/b/c",
    "http://b/b/c", "http://[::1]/b/c", "http://0x7f.1/b/c", "http://a/b/c%20d?%27#%60",
    "http://a/\u{E9}?\u{E9}#\u{E9}", "https://a/b/c", "ws://a/b/c", "ftp://a/b/c;type=i", "ftp://a/b/d",
    "file:///C:/a", "file:///C:/b", "file:///a", "file://h/a", "file:///", "file:",
    "foo://h/a", "foo://h", "foo://h/", "foo://h?q", "foo://", "foo:///", "foo://u@h:1/a?q#f",
    "foo:/a/b", "foo:/a/c", "foo:/.//b", "foo:/", "foo:", "foo:?q", "foo:#f",
    "foo:a", "foo:a?q", "foo:a#f", "foo:b", "foo:a?q#f", "foo:a ?q", "mailto:a", "mailto:a#f",
    "mailto:a?x", "mailto:b",
  ].freeze

  # WHATWG_Parser#scheme? tells a string that starts with a scheme without
  # preprocessing it, as it does with preprocessing.
  def test_scheme_is_told_as_after_preprocessing
    parser = URI::WHATWG_PARSER
    [
      "http:", "http://a/", "a:", "A:", "a+b-c.d:x", "a1:", "1a:", ":", "", "a", "a/b:c", "-a:", "+a:", ".a:",
      " http:", "\thttp:", "\u0000http:", "ht\ttp:", "ht\ntp:", "http :", "h\u{E9}:", "\u{E9}a:", "a\u{E9}:b",
      "http:\u{E9}", "a:\xFF".b, "\xFFa:".b, "a:\xFF".dup.force_encoding("UTF-8"), "\xFFa:".dup.force_encoding("UTF-8"),
      "http:".encode("UTF-16LE"), "http:".encode("Shift_JIS"), "\u{3042}:".encode("Shift_JIS"),
      "a:".encode("US-ASCII"), "a:\xE9".dup.force_encoding("ISO-8859-1"),
      "/a/b?c", "?q", "#f", "//h/p", "./a:b", "../a", ".", "%41:", "[a]:", "_a:", "~", "*:", "\u{E9}", "\u{E9}/a",
      "\u00A0http:", " /a", "\u007F/a", "\u0080a:", "/", "\\a:", "/a".encode("UTF-16LE"), "/\xFF".b,
      "/\xFF".dup.force_encoding("UTF-8"), "/a".encode("Shift_JIS"), "\u{3042}".encode("Shift_JIS"),
      "d", "example.com", "a/b", "a?b:c", "a#b:c", "a b:", "a\tb:", "a\t:", "a\n:", "a\r:", "ab\t\n:c", "a:\t",
      "a ", "a \t:", "a\u0001:", "a\u0001", "a\u007F:", "a\u{E9}:", "a%3A", "a.b+c-d", "a.b+c-d/", "a\u00A0:",
      "A", "a\t", "\ta:", "a\t ", " a:", "a.\t:b",
    ].each do |str|
      expected = begin
        scheme, = parser.__send__(:parse_scheme, parser.__send__(:preprocess, parser.__send__(:to_utf8, str)))
        !scheme.nil?
      rescue => e
        e.class
      end
      actual = begin
        parser.__send__(:scheme?, str)
      rescue => e
        e.class
      end
      assert_equal(expected, actual, str.dump)
    end
  end

  # A relative reference is parsed by URI::RFC3986_PARSER, and one that
  # starts with "/", "?", "#" or ".", as most do, is given to it without
  # being read as a URL first.
  REFERENCES_FOR_RFC3986 = [
    "/a/b?c", "/a/b?c#d", "?q", "#f", "//h/p", "//u@h:1/p?q#f", "./a:b", "../a", ".", "", "a", "a/b",
    "a/b:c", "1a:b", "%41:b", "/\u{E9}", "\u{E9}", " /a", "/a b", "/a%zz", "//[::1]/", "//h:x/", "/a#b#c",
  ].freeze

  def test_relative_reference_is_parsed_by_rfc3986_parser
    REFERENCES_FOR_RFC3986.each do |str|
      %i[parse split].each do |method|
        expected = begin
          result = URI::RFC3986_PARSER.public_send(method, str)
          method == :parse ? [result.class, result.to_s, result.parser, result.__send__(:component_ary)] : result
        rescue URI::Error => e
          [e.class, e.message]
        end
        actual = begin
          result = URI::WHATWG_PARSER.public_send(method, str)
          method == :parse ? [result.class, result.to_s, result.parser, result.__send__(:component_ary)] : result
        rescue URI::Error => e
          [e.class, e.message]
        end
        assert_equal(expected, actual, "#{method} #{str.dump}")
      end
    end
  end

  def test_reference_starting_with_a_slash_a_query_a_fragment_or_a_dot_is_not_read_as_a_url
    read = []
    parser = Class.new(URI::WHATWG_Parser) do
      define_method(:quick_split) do |str|
        read << str
        super(str)
      end
      private :quick_split
    end.new
    ["/a/b?c", "?q", "#f", "//h/p", "/", "/\u{E9}", "./a", "../a", ".", ".a:b"].each do |str|
      read.clear
      [:parse, :split].each do |method|
        begin
          parser.public_send(method, str)
        rescue URI::InvalidURIError
        end
      end
      assert_equal([], read, str)
    end
    ["http://a/", "a:b", "a\t:b", "d", "1a:b", " /a", "/a".encode("UTF-16LE"), "/\xFF".b].each do |str|
      read.clear
      [:parse, :split].each do |method|
        begin
          parser.public_send(method, str)
        rescue URI::InvalidURIError
        end
      end
      assert_equal([str, str], read, str.dump)
    end
  end

  # WHATWG_Parser#relative_path finds the path that Generic#route_from_path
  # finds, more quickly.
  ROUTED_PATHS = [
    "", "/", "//", "///", "/a", "/a/", "/a/b", "/a/b/", "/a/b/c", "/a/b/d", "/a/c", "/a//b", "/a//",
    "//a", "//a/b", "/b", "/b/c", "/a/bc", "/a/b/c/d", "/x/y/z", "a", "a/", "a/b", "/a:b", "/a/b:c",
    "/a:b/c", "/:", "/a/.", "/a/..", "/./a", "/../a", "/a/./b", "/a/../b", ".", "..", "./a", "../a",
    "/.a", "/a.", "/..a", "/a/.b/", "/%2e", "/%2e%2e/a", "/a%2Fb", "/\u{E9}/\u{E9}", "/C:/a", "/C:",
  ].freeze

  def test_relative_path_is_the_path_that_route_from_path_finds
    generic = URI::Generic.build(path: "/")
    random_paths = Array.new(300) do |i|
      random = Random.new(i)
      segments = Array.new(random.rand(5)) { %w[a b a: . .. ab].sample(random: random) }
      "#{random.rand(4).zero? ? "" : "/"}#{segments.join("/")}#{random.rand(3).zero? ? "/" : ""}"
    end
    paths = (ROUTED_PATHS + random_paths).uniq
    paths.each do |src|
      paths.each do |dst|
        expected = generic.__send__(:route_from_path, src, dst)
        assert_equal(expected, URI::WHATWG_PARSER.__send__(:relative_path, src, dst), "#{src.inspect} -> #{dst.inspect}")
      end
    end
  end

  # A relative reference of a route is the URI that Generic.new makes of
  # its components with URI::RFC3986_PARSER.
  def test_relative_reference_is_what_generic_new_makes
    variables = %i[@scheme @user @password @host @port @path @query @opaque @fragment @parser]
    describe = ->(uri, given) {
      [uri.class, uri.instance_variables] + variables.map { |v|
        value = uri.instance_variable_get(v)
        value.is_a?(String) ? [value, value.encoding, value.frozen?, given.any? { |g| g.equal?(value) }] : value
      }
    }
    ["u", "u:p", "u:p:q", ":p", "", nil].product(
      [nil, "h", ""], [nil, 0, 8080], ["", "../x", "/a/b".freeze, "./a:b", "\u{E9}"],
      [nil, "", "q", "a=b&c"], [nil, "", "f", "%41", "a b", "\u{E9}", "a\tb", "f".encode("US-ASCII")],
    ) do |userinfo, host, port, path, query, fragment|
      given = [userinfo, host, path, query, fragment].compact
      expected = URI::Generic.new(nil, userinfo, host, port, nil, path, nil, nil, fragment, URI::RFC3986_PARSER)
      expected.__send__(:set_query, query) if query
      actual = URI::WHATWG_PARSER.__send__(:relative_reference, userinfo: userinfo, host: host, port: port,
                                                                path: path, query: query, fragment: fragment)
      assert_equal(describe[expected, given], describe[actual, given], [userinfo, host, port, path, query, fragment].inspect)
    end
  end

  # Paths with many directories, which differ after a number of them
  # around the number of directories that are tried one by one.
  def test_relative_path_of_deep_paths_is_the_path_that_route_from_path_finds
    generic = URI::Generic.build(path: "/")
    paths = []
    [0, 1, 7, 8, 9, 31, 32, 33, 34, 63, 64, 65, 100].each do |depth|
      common = "/a" * depth
      paths << "#{common}/x" << "#{common}/x/" << "#{common}/y/z" << "#{common}b/c" << "#{common}" << "#{common}/"
      paths << "#{common}//x" << "#{common}/x:y" << "#{common}/\u{E9}/x" << "#{common}/x" + "/b" * depth
    end
    paths.uniq!
    paths.each do |src|
      paths.each do |dst|
        expected = generic.__send__(:route_from_path, src, dst)
        assert_equal(expected, URI::WHATWG_PARSER.__send__(:relative_path, src, dst), "#{src.inspect} -> #{dst.inspect}")
      end
    end
  end

  def test_route_of_long_paths_takes_linear_time
    assert_linear_performance([1_000, 10_000, 100_000], rehearsal: 3, pre: ->(n) { URI("http://h/" + "a/" * n + "x") }) do |base|
      base.route_to("http://h/b")
    end
    assert_linear_performance([1_000, 10_000, 100_000], rehearsal: 3, pre: ->(n) { [URI("http://h/" + "a/" * n + "x"), "http://h/" + "a/" * n + "y/" + "b/" * n] }) do |base, target|
      base.route_to(target)
    end
  end

  # A URL is parsed from its string into the same URL, so a fragment, a
  # query, or an authority is known to resolve to the target without
  # resolving it, and a path does not unless the authorities are the same,
  # when it is resolved to the components to compare, or unless it may be
  # read as an authority, when the URL is resolved.
  def test_route_resolves_few_candidates
    resolved = []
    parser = Class.new(URI::WHATWG_Parser) do
      define_method(:resolves_to?) do |base, reference, expected|
        resolved << reference.to_s
        super(base, reference, expected)
      end
      private :resolves_to?
    end.new
    {
      ["http://u:p@a:81/b/c?q#f", "http://u:p@a:81/b/c?q#f"] => ["#f", []],
      ["http://a/b/c?q#f", "http://a/b/c?q"] => ["", []],
      ["http://a/b/c", "http://a/b/c#f"] => ["#f", []],
      ["http://a/b/c?q", "http://a/b/c?r#f"] => ["?r#f", []],
      ["http://a/b/c", "http://b/b/c"] => ["//b/b/c", []],
      ["http://u:p@a:81/b/c?q#f", "http://a/x/y?z"] => ["//a/x/y?z", []],
      ["http://a:81/b", "http://a/b"] => ["//a/b", []],
      ["file:///a", "file://h/a"] => ["//h/a", []],
      ["mailto:a", "mailto:a#f"] => ["#f", []],
      ["mailto:a#f", "mailto:a"] => ["mailto:a", []],
      ["http://a/b/c", "http://a/b/d"] => ["d", []],
      ["http://a/b/c", "http://a/x?q"] => ["../x?q", []],
      ["http://a/b/c?x", "http://a/b/c"] => ["c", []],
      ["http://a/b/c", "http://b//x"] => ["//b//x", ["..//x", "////x"]],
    }.each do |(base, target), (route, resolved_routes)|
      resolved.clear
      base_url = parser.parse(base)
      target_url = parser.parse(target)
      assert_equal(route, parser.__send__(:route, base_url, target_url).to_s, "#{base} -> #{target}")
      assert_equal(resolved_routes, resolved, "#{base} -> #{target}")
    end
  end

  def test_route_is_the_route_found_by_resolving_the_candidates
    urls = (ROUTED_URLS + URLS_TO_WRITE).uniq.map { |s| URI::WHATWG_PARSER.parse(s) }
    urls += [
      ["web+demo:/a", :path=, "//p"], ["web+demo:/a", :path=, "/..//p"], ["foo://h/a", :host=, ""],
      ["http://a/b", :scheme=, "https"], ["http://a/b", :userinfo=, "u:p"], ["http://a/b", :port=, "81"],
    ].map { |s, setter, value| URI::WHATWG_PARSER.parse(s).tap { |u| u.public_send(setter, value) } }
    urls.each do |base|
      urls.each do |target|
        message = "#{base} -> #{target}"
        expected = resolved_route(base, target)
        route = URI::WHATWG_PARSER.__send__(:route, base, target)
        assert_equal([expected.class, expected.to_s, expected.parser], [route.class, route.to_s, route.parser], message)
        assert_equal(target.to_s, (base + route).to_s, message)
        assert_not_same(target, route, message)
      end
    end
  end

  # --- serialization -------------------------------------------------

  # The URL serializer writes "//" only for a URL with a host, which
  # Generic#to_s writes for any file or postgres URI.
  def test_to_s_of_a_postgres_url_without_a_host
    {
      "postgres:/x" => "postgres:/x",
      "postgres:/.//x" => "postgres:/.//x",
      "postgres:/" => "postgres:/",
      "postgres:" => "postgres:",
      "postgres:?q#f" => "postgres:?q#f",
      "postgres:/x?q#f" => "postgres:/x?q#f",
    }.each do |input, expected|
      uri = URI::WHATWG_PARSER.parse(input)
      assert_equal(expected, uri.to_s, input)
      assert_equal(expected, uri.to_str, input)
    end
  end

  def test_to_s_of_a_postgres_url_with_a_host
    assert_equal("postgres://h/x", URI::WHATWG_PARSER.parse("postgres://h/x").to_s)
    assert_equal("postgres:///x", URI::WHATWG_PARSER.parse("postgres:///x").to_s)
    assert_equal("postgres://", URI::WHATWG_PARSER.parse("postgres://").to_s)
  end

  def test_postgres_url_without_a_host
    uri = URI::WHATWG_PARSER.parse("postgres:/x")
    assert_not_equal(URI::WHATWG_PARSER.parse("postgres:///x"), uri)
    assert_equal("postgres:/a/c", URI::WHATWG_PARSER.join("postgres:/a/b", "c").to_s)
    assert_equal("postgres:/a/c", (URI::WHATWG_PARSER.parse("postgres:/a/b") + "c").to_s)
    assert_equal("#<URI::Generic postgres:/x>", uri.inspect)
    uri.path = "y"
    assert_equal("postgres:/y", uri.to_s)
  end

  def test_to_s_of_an_rfc3986_postgres_uri_without_a_host
    assert_equal("postgres:///x", URI::RFC3986_PARSER.parse("postgres:/x").to_s)
  end

  # The string of a URL as Generic#to_s writes it, without the "//" that
  # it writes for a URL without a host.
  GENERIC_TO_S = URI::Generic.instance_method(:to_s).super_method

  def generic_to_s(uri)
    str = GENERIC_TO_S.bind(uri).call
    prefix = "#{uri.scheme}://"
    uri.host.nil? && str.start_with?(prefix) ? "#{uri.scheme}:#{str[prefix.size..-1]}" : str
  end

  URLS_TO_WRITE = [
    "http://example.com/", "HTTP://EXAMPLE.COM:80/a?b#c", "https://example.com:8443/a/../b?#",
    "http://u@h/", "http://u:p@h:1/", "http://:p@h/", "http://u:@h/", "http://a;b=c:d:e@h/",
    "http://0x7f.1/", "http://[::1]:8080/", "http://ex%61mple.com/a%20b?c%20d#e%20f",
    "http://h/?", "http://h/#", "http://h?q", "http://h#f", "http://h/a?b'c#d`e", "http://h/\u00e9?\u00e9#\u00e9",
    "ws://h/", "wss://h:443/", "ftp://h/a;type=i", "ftp://u:p@h:2121/a", "file:///a", "file://h/a",
    "file://localhost/a", "file:///C:/a", "file:", "file:?q#f", "foo://h", "foo://h:80/a", "foo://",
    "foo:///", "foo://u@h/", "foo://[::1]/", "foo:/a", "foo:/.//a", "foo:", "foo:?q#f", "foo:a",
    "foo:a?b#c", "foo://h/?#", "mailto:a@b", "javascript:alert(1)", "data:,a", "blob:http://h/a",
    "postgres:/x", "postgres://h/x", "sc://\u00e9/", "sc://%/",
  ].freeze

  def test_to_s_of_a_url_is_as_generic_to_s
    URLS_TO_WRITE.each do |input|
      uri = URI::WHATWG_PARSER.parse(input)
      url_methods_to_s = URI::WHATWG_Parser::URLMethods.instance_method(:to_s).bind(uri)
      assert_equal(generic_to_s(uri), url_methods_to_s.call, input)
      str = url_methods_to_s.call
      assert_equal(generic_to_s(uri).encoding, str.encoding, input)
      assert_not_predicate(str, :frozen?, input)
      str << "x"
      assert_equal(generic_to_s(uri), url_methods_to_s.call, input)
    end
  end

  def test_to_s_of_a_url_changed_by_setters_is_as_generic_to_s
    [
      ["foo://h/a", :host=, ""], ["foo://h/a", :host=, nil], ["foo://h:1/a", :port=, nil],
      ["foo://u:p@h/a", :password=, ""], ["foo://u:p@h/a", :user=, ""], ["http://h/a", :port=, 80],
      ["http://h/a", :port=, 81], ["http://h/a", :scheme=, "https"], ["http://h:443/a", :scheme=, "https"],
      ["foo:/a", :path=, "//b"], ["foo://h/a", :path=, ""], ["http://h/a", :query=, ""],
      ["http://h/a", :fragment=, ""], ["http://h/a?b#c", :query=, nil], ["foo:a", :opaque=, "b"],
    ].each do |input, setter, value|
      uri = URI::WHATWG_PARSER.parse(input)
      uri.public_send(setter, value)
      url_methods_to_s = URI::WHATWG_Parser::URLMethods.instance_method(:to_s).bind(uri)
      assert_equal(generic_to_s(uri), url_methods_to_s.call, "#{input} #{setter} #{value.inspect}")
    end
  end

  # --- normalize -----------------------------------------------------

  # A URI built by WHATWG_PARSER is already normalized by the URL
  # Standard. The normalization of RFC 3986 URIs would make another URL
  # of it, such as by adding a path to a non-special URL or by changing
  # the case of an opaque host.
  def test_normalize_keeps_the_url
    [
      "foo://h",
      "foo://H/",
      "foo://H%c3%a9/",
      "foo:",
      "foo:/a",
      "mailto:X",
      "http://h/",
      "http://h/a%c3%a9?Q#F",
      "file:///C:/a",
    ].each do |str|
      uri = URI::WHATWG_PARSER.parse(str)
      assert_equal(uri.to_s, uri.normalize.to_s, str)
    end
  end

  def test_normalize_bang_keeps_the_url
    uri = URI::WHATWG_PARSER.parse("foo://H")
    uri.normalize!
    assert_equal("foo://H", uri.to_s)
  end

  def test_normalized_uri_keeps_the_setters
    uri = URI::WHATWG_PARSER.parse("http://h/").normalize
    uri.host = "\u{E9}"
    assert_equal("http://xn--9ca/", uri.to_s)
  end

  def test_rfc3986_uris_keep_their_normalization
    assert_equal("foo://h/", URI::RFC3986_PARSER.parse("foo://H").normalize.to_s)
    assert_equal("http://h/", URI::RFC3986_PARSER.parse("HTTP://H").normalize.to_s)
  end

  # --- equality (URL equivalence) ------------------------------------

  # Two URIs built by WHATWG_PARSER are equal when their serializations
  # are (https://url.spec.whatwg.org/#url-equivalence); the URIs are not
  # normalized as RFC 3986 URIs are.
  def test_equal_uris
    assert_equal(URI::WHATWG_PARSER.parse("http://h/a?q#f"), URI::WHATWG_PARSER.parse("http://h/a?q#f"))
    assert_equal(URI::WHATWG_PARSER.parse("HTTP://H"), URI::WHATWG_PARSER.parse("http://h/"))
    assert_equal(URI::WHATWG_PARSER.parse("http://h:80/"), URI::WHATWG_PARSER.parse("http://h/"))
    assert_equal(URI::WHATWG_PARSER.parse("mailto:x"), URI::WHATWG_PARSER.parse("mailto:x"))
  end

  def test_non_special_uris_with_and_without_an_empty_path_differ
    assert_not_equal(URI::WHATWG_PARSER.parse("foo://h"), URI::WHATWG_PARSER.parse("foo://h/"))
    assert_not_equal(URI::WHATWG_PARSER.parse("foo://h/"), URI::WHATWG_PARSER.parse("foo://h"))
  end

  def test_opaque_hosts_differing_in_case_differ
    assert_not_equal(URI::WHATWG_PARSER.parse("foo://H/"), URI::WHATWG_PARSER.parse("foo://h/"))
  end

  def test_uris_differing_in_a_component_differ
    base = URI::WHATWG_PARSER.parse("http://u:p@h:8080/a?q#f")
    [
      "https://u:p@h:8080/a?q#f",
      "http://x:p@h:8080/a?q#f",
      "http://u:x@h:8080/a?q#f",
      "http://u:p@x:8080/a?q#f",
      "http://u:p@h:8081/a?q#f",
      "http://u:p@h:8080/x?q#f",
      "http://u:p@h:8080/a?x#f",
      "http://u:p@h:8080/a?q#x",
      "http://u:p@h:8080/a?q",
      "http://u:p@h:8080/a#f",
      "http://u:p@h:8080/a?q#",
    ].each do |str|
      assert_not_equal(base, URI::WHATWG_PARSER.parse(str), str)
    end
  end

  def test_equality_after_a_setter
    uri = URI::WHATWG_PARSER.parse("http://h/")
    uri.path = "a"
    assert_equal(URI::WHATWG_PARSER.parse("http://h/a"), uri)
  end

  # scheme= keeps the class, which the URL Standard does not have.
  def test_equality_ignores_the_class
    uri = URI::WHATWG_PARSER.parse("http://h/")
    uri.scheme = "https"
    assert_instance_of(URI::HTTP, uri)
    assert_equal(URI::WHATWG_PARSER.parse("https://h/"), uri)
    assert_equal(uri, URI::WHATWG_PARSER.parse("https://h/"))
  end

  def test_whatwg_and_rfc3986_uris_differ
    assert_not_equal(URI::WHATWG_PARSER.parse("http://h/"), URI::RFC3986_PARSER.parse("http://h/"))
    assert_not_equal(URI::RFC3986_PARSER.parse("http://h/"), URI::WHATWG_PARSER.parse("http://h/"))
  end

  def test_rfc3986_uris_keep_their_equality
    assert_equal(URI::RFC3986_PARSER.parse("http://h"), URI::RFC3986_PARSER.parse("http://h/"))
    assert_equal(URI::RFC3986_PARSER.parse("foo://H/"), URI::RFC3986_PARSER.parse("foo://h/"))
  end

  def test_equality_returns_true_or_false
    whatwg = URI::WHATWG_PARSER.parse("http://h/")
    rfc3986 = URI::RFC3986_PARSER.parse("http://h/")
    assert_same(true, whatwg == URI::WHATWG_PARSER.parse("http://h/"))
    assert_same(false, whatwg == URI::WHATWG_PARSER.parse("http://x/"))
    assert_same(false, whatwg == rfc3986)
    assert_same(false, rfc3986 == whatwg)
    assert_same(false, whatwg == "http://h/")
    assert_same(false, whatwg == nil)
    assert_same(true, rfc3986 == URI::RFC3986_PARSER.parse("http://h/"))
  end

  def test_uri_is_not_equal_to_a_string
    assert_not_equal(URI::WHATWG_PARSER.parse("http://h/"), "http://h/")
    assert_not_equal(URI::WHATWG_PARSER.parse("http://h/"), nil)
  end

  # eql? and hash agree with ==: two URLs of the same class are eql?
  # when their serializations are equal, and only then.
  def test_eql_and_hash_of_equal_urls
    [["http://h/a?q#f", "http://h/a?q#f"], ["HTTP://H", "http://h/"], ["http://h:80/", "http://h/"],
     ["file:///a?q#f", "file:///a?q#f"], ["file://localhost/a", "file:///a"], ["mailto:x", "mailto:x"],
     ["foo://h/p?q#f", "foo://h/p?q#f"]].each do |a, b|
      x = URI::WHATWG_PARSER.parse(a)
      y = URI::WHATWG_PARSER.parse(b)
      assert_operator(x, :eql?, y, "#{a} eql? #{b}")
      assert_operator(y, :eql?, x, "#{b} eql? #{a}")
      assert_equal(x.hash, y.hash, "#{a} and #{b}")
    end
  end

  def test_urls_differing_in_a_component_are_not_eql
    [["file:///a?x", "file:///a?y"], ["file:///a#x", "file:///a#y"], ["file:///a", "file:///a?"],
     ["file:///a", "file:///a#"], ["http://h/a?x", "http://h/a?y"], ["http://h/a#x", "http://h/a#y"],
     ["http://u@h/", "http://h/"], ["http://h:8080/", "http://h/"], ["foo://h", "foo://h/"],
     ["foo://H/", "foo://h/"]].each do |a, b|
      x = URI::WHATWG_PARSER.parse(a)
      y = URI::WHATWG_PARSER.parse(b)
      assert_not_operator(x, :eql?, y, "#{a} eql? #{b}")
      assert_not_operator(y, :eql?, x, "#{b} eql? #{a}")
      assert_equal(2, [x, y].uniq.size, "#{a} and #{b}")
      assert_equal(2, { x => 1, y => 2 }.size, "#{a} and #{b}")
    end
  end

  def test_eql_after_a_setter
    uri = URI::WHATWG_PARSER.parse("file:///a")
    uri.query = "q"
    assert_not_operator(uri, :eql?, URI::WHATWG_PARSER.parse("file:///a"))
    assert_operator(uri, :eql?, URI::WHATWG_PARSER.parse("file:///a?q"))
    assert_equal(URI::WHATWG_PARSER.parse("file:///a?q").hash, uri.hash)
  end

  # As for any URI, eql? requires the same class, unlike ==.
  def test_eql_requires_the_same_class
    uri = URI::WHATWG_PARSER.parse("http://h/")
    uri.scheme = "https"
    assert_equal(URI::WHATWG_PARSER.parse("https://h/"), uri)
    assert_not_operator(uri, :eql?, URI::WHATWG_PARSER.parse("https://h/"))
  end

  def test_whatwg_and_rfc3986_uris_are_not_eql
    whatwg = URI::WHATWG_PARSER.parse("http://h/")
    rfc3986 = URI::RFC3986_PARSER.parse("http://h/")
    assert_not_operator(whatwg, :eql?, rfc3986)
    assert_not_operator(rfc3986, :eql?, whatwg)
    assert_not_operator(whatwg, :eql?, "http://h/")
    assert_not_operator(whatwg, :eql?, nil)
  end

  def test_rfc3986_uris_keep_their_eql
    assert_operator(URI::RFC3986_PARSER.parse("file:///a?x"), :eql?, URI::RFC3986_PARSER.parse("file:///a?y"))
  end

  # --- RFC2396-compatible methods (obsolete, delegated) --------------

  def test_extract_delegates_to_rfc2396
    EnvUtil.suppress_warning do
      assert_equal(["http://example.com"], URI::WHATWG_PARSER.extract("x http://example.com y"))
      assert_equal([], URI::WHATWG_PARSER.extract("x http://example.com y", ["ftp"]))
      assert_equal(["http://example.com"], URI::WHATWG_PARSER.extract("http://example.com", ["http"]))
    end
  end

  def test_extract_with_block
    EnvUtil.suppress_warning do
      found = []
      URI::WHATWG_PARSER.extract("http://example.com") { |u| found << u }
      assert_equal(["http://example.com"], found)
    end
  end

  def test_make_regexp_delegates_to_rfc2396
    EnvUtil.suppress_warning do
      assert_match(URI::WHATWG_PARSER.make_regexp, "http://example.com")
      assert_match(URI::WHATWG_PARSER.make_regexp(["http"]), "http://example.com")
      assert_no_match(URI::WHATWG_PARSER.make_regexp(["ftp"]), "http://example.com")
    end
  end

  def test_escape_delegates_to_rfc2396
    EnvUtil.suppress_warning do
      assert_equal("a%20b", URI::WHATWG_PARSER.escape("a b"))
      assert_equal("%61b", URI::WHATWG_PARSER.escape("ab", /a/))
    end
  end

  def test_unescape_delegates_to_rfc2396
    EnvUtil.suppress_warning do
      assert_equal("a b", URI::WHATWG_PARSER.unescape("a%20b"))
      assert_equal("a%20b", URI::WHATWG_PARSER.unescape("a%20b", /%41/))
    end
  end

  def test_uri_extract_and_regexp_work_after_switch
    URI.parser = URI::WHATWG_PARSER

    EnvUtil.suppress_warning do
      assert_equal(["http://example.com"], URI.extract("http://example.com"))
      assert_match(URI.regexp, "http://example.com")
    end
  end

  def test_obsolete_methods_warn_when_verbose
    assert_warning(/URI::WHATWG_PARSER\.extract is obsolete/) { URI::WHATWG_PARSER.extract("") }
    assert_warning(/URI::WHATWG_PARSER\.make_regexp is obsolete/) { URI::WHATWG_PARSER.make_regexp }
    assert_warning(/URI::WHATWG_PARSER\.escape is obsolete/) { URI::WHATWG_PARSER.escape("") }
    assert_warning(/URI::WHATWG_PARSER\.unescape is obsolete/) { URI::WHATWG_PARSER.unescape("") }
  end

  def test_obsolete_methods_do_not_warn_when_not_verbose
    verbose, $VERBOSE = $VERBOSE, false
    stderr, $stderr = $stderr, StringIO.new
    URI::WHATWG_PARSER.extract("")
    URI::WHATWG_PARSER.make_regexp
    URI::WHATWG_PARSER.escape("")
    URI::WHATWG_PARSER.unescape("")
    assert_equal("", $stderr.string)
  ensure
    $stderr = stderr
    $VERBOSE = verbose
  end

  # --- preprocessing -------------------------------------------------
  # https://url.spec.whatwg.org/#concept-basic-url-parser (steps 1-3)

  SIMPLE = ["http", nil, "example.com", nil, nil, "/", nil, nil, nil].freeze

  def split(str)
    URI::WHATWG_PARSER.split(str)
  end

  def test_split_strips_leading_and_trailing_spaces
    assert_equal(SIMPLE, split("  http://example.com/  "))
  end

  def test_split_strips_leading_and_trailing_c0_controls
    assert_equal(SIMPLE, split("\x00\x01\x1Fhttp://example.com/\x1F\x0B\x00"))
  end

  def test_split_strips_every_c0_control_and_space_at_both_ends
    all = (0x00..0x20).map(&:chr).join
    assert_equal(SIMPLE, split("#{all}http://example.com/#{all}"))
  end

  def test_split_does_not_strip_just_outside_c0_control_or_space_range
    # U+0021 "!" and U+007F DELETE are not C0 control or space.
    assert_equal("/!", split("http://example.com/!")[5])
    assert_not_equal(SIMPLE, split("http://example.com/\x7F"))
  end

  def test_split_does_not_strip_non_ascii_whitespace
    # U+00A0 NO-BREAK SPACE and U+3000 IDEOGRAPHIC SPACE are kept.
    assert_not_equal(SIMPLE, split("http://example.com/\u00A0"))
    assert_not_equal(SIMPLE, split("http://example.com/\u3000"))
  end

  def test_split_removes_tab_and_newlines_anywhere
    assert_equal(SIMPLE, split("ht\ttp://exa\nmple.com\r/"))
    assert_equal(SIMPLE, split("\r\nhttp://example.com/\t"))
  end

  def test_split_keeps_other_inner_c0_controls_and_spaces
    # Only tab, LF and CR are removed from the inside of the input.
    assert_not_equal(SIMPLE, split("http://example.com/a\x0Bb"))
    assert_not_equal(SIMPLE, split("http://example.com/a\x0Cb"))
    assert_not_equal(SIMPLE, split("http://example.com/a b"))
  end

  def test_split_does_not_modify_its_argument
    str = +"  ht\ttp://example.com/  "
    split(str)
    assert_equal("  ht\ttp://example.com/  ", str)
  end

  def test_split_accepts_frozen_string
    assert_equal(SIMPLE, split(" http://example.com/ ".freeze))
  end

  def test_split_strips_in_linear_time
    # Inner runs of C0 control or space must not cause backtracking.
    pre = ->(n) { "http://example.com/" + " " * n + "a" }
    assert_linear_performance((1..5).map { |i| 10**i }, pre: pre) do |uri|
      split(uri)
    end
  end

  # --- input encoding ------------------------------------------------

  def test_split_accepts_us_ascii_and_binary_ascii_only_input
    assert_equal(SIMPLE, split("http://example.com/".encode("US-ASCII")))
    assert_equal(SIMPLE, split("http://example.com/".b))
  end

  def test_split_converts_other_encodings_to_utf8
    assert_equal(SIMPLE, split("http://example.com/".encode("UTF-16LE")))
    assert_equal(SIMPLE, split(" http://example.com/ ".encode("UTF-16BE")))
  end

  def test_split_returns_utf8_components
    split("http://example.com/".encode("UTF-16LE")).compact.each do |component|
      assert_equal(Encoding::UTF_8, component.encoding, component)
    end
  end

  def test_split_rejects_invalid_byte_sequence
    assert_raise(URI::InvalidURIError) { split("http://example.com/\xFF") }
    assert_raise(URI::InvalidURIError) { split("http://example.com/\xE3\x81") }
  end

  def test_split_rejects_binary_input_with_non_ascii_bytes
    assert_raise(URI::InvalidURIError) { split("http://example.com/\xE3\x81\x82".b) }
  end

  def test_split_rejects_invalid_utf16_input
    # An unpaired high surrogate (U+D800) is not a valid UTF-16 sequence.
    lone_surrogate = ("http://example.com/".encode("UTF-16LE").b + "\x00\xD8".b).force_encoding("UTF-16LE")
    assert_raise(URI::InvalidURIError) { split(lone_surrogate) }
  end

  # --- scheme --------------------------------------------------------
  # https://url.spec.whatwg.org/#scheme-start-state
  # https://url.spec.whatwg.org/#scheme-state
  # https://url.spec.whatwg.org/#no-scheme-state

  def test_split_lowercases_scheme
    assert_equal("http", split("HTTP://example.com/")[0])
    assert_equal("https", split("HtTpS://example.com/")[0])
    assert_equal("foo", split("FOO:bar")[0])
  end

  def test_split_scheme_may_contain_digits_plus_hyphen_and_dot
    assert_equal("a+b-c.d0", split("a+b-c.d0:x")[0])
    assert_equal("a9", split("a9:x")[0])
  end

  def test_split_single_letter_scheme
    assert_equal("a", split("a:x")[0])
    assert_equal("z", split("Z:x")[0])
  end

  def test_split_scheme_letter_boundaries
    # "A", "Z", "a", "z" start a scheme; "@", "[", "`", "{" (their
    # neighbours in ASCII) do not.
    %w[A Z a z].each { |c| assert_equal(c.downcase, split("#{c}:x")[0], c) }
    ["@", "[", "`", "{"].each { |c| assert_raise(URI::InvalidURIError, c) { split("#{c}a:x") } }
  end

  def test_split_scheme_digit_boundaries
    # "0" and "9" may follow the first letter; "/" (before "0") may not.
    assert_equal("a0", split("a0:x")[0])
    assert_equal("a9", split("a9:x")[0])
    # Without a scheme, it is a relative reference.
    assert_equal([nil, nil, nil, nil, nil, "a/:x", nil, nil, nil], split("a/:x"))
  end

  def test_split_scheme_must_start_with_letter
    %w[1a:x +a:x -a:x .a:x].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_scheme_rejects_other_characters
    ["a_b:x", "a b:x", "a%62:x", "a!b:x"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_scheme_rejects_non_ascii_letters
    # U+212A KELVIN SIGN lowercases to "k" with Unicode case mapping, but
    # it is not an ASCII alpha.
    ["\u00E9:x", "a\u00E9:x", "\u212A:x", "\u212Ahttp:x"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_without_scheme_is_rfc3986
    ["example.com", "/path", "//example.com/", "?q", "#f", ""].each do |input|
      assert_equal(URI::RFC3986_PARSER.split(input), split(input), input.inspect)
    end
    ["   ", ":", ":foo"].each do |input|
      assert_raise(URI::InvalidURIError, input.inspect) { split(input) }
    end
  end

  def test_parse_without_scheme_is_rfc3986
    uri = URI::WHATWG_PARSER.parse("example.com")
    assert_equal(["example.com", nil], [uri.path, uri.host])
    assert_same(URI::RFC3986_PARSER, uri.parser)
  end

  def test_split_uses_first_colon_as_scheme_delimiter
    assert_equal(["foo", "bar:baz"], split("foo:bar:baz").values_at(0, 6))
  end

  def test_split_special_schemes_are_hierarchical
    %w[http https ws wss ftp].each do |scheme|
      assert_equal(
        [scheme, nil, "example.com", nil, nil, "/", nil, nil, nil],
        split("#{scheme}://example.com/"),
        scheme
      )
    end
  end

  def test_split_file_scheme_is_hierarchical
    # file is a special scheme. Its own states (file state, file host
    # state, ...) are not implemented yet.
    assert_equal(["file", nil], split("FILE:///tmp/a").values_at(0, 6))
  end

  def test_split_non_special_scheme_with_opaque_path
    assert_equal(["foo", nil, nil, nil, nil, nil, "bar", nil, nil], split("foo:bar"))
  end

  def test_split_non_special_scheme_with_empty_opaque_path
    assert_equal(["foo", nil, nil, nil, nil, nil, "", nil, nil], split("foo:"))
  end

  def test_split_non_special_scheme_with_path
    assert_equal(["foo", nil, nil, nil, nil, "/bar", nil, nil, nil], split("foo:/bar"))
  end

  def test_split_non_special_scheme_with_authority
    assert_equal(["foo", nil, "host", nil, nil, "/bar", nil, nil, nil], split("foo://host/bar"))
  end

  def test_split_scheme_that_only_resembles_a_special_one_is_non_special
    # "http" is special only as the whole scheme.
    assert_equal("httpx", split("httpx:bar")[0])
    assert_equal("bar", split("httpx:bar")[6])
    assert_equal("bar", split("htt:bar")[6])
  end

  def test_parse_non_special_opaque_round_trip
    assert_equal("foo:bar", URI::WHATWG_PARSER.parse("foo:bar").to_s)
    assert_equal("foo:", URI::WHATWG_PARSER.parse("foo:").to_s)
  end

  # --- authority -----------------------------------------------------
  # https://url.spec.whatwg.org/#special-authority-slashes-state
  # https://url.spec.whatwg.org/#special-authority-ignore-slashes-state
  # https://url.spec.whatwg.org/#path-or-authority-state
  # https://url.spec.whatwg.org/#authority-state
  # https://url.spec.whatwg.org/#host-state

  USERINFO, HOST, PORT, PATH, OPAQUE = 1, 2, 3, 5, 6

  def test_split_special_authority_ignores_any_number_of_slashes
    ["http:example.com/", "http:/example.com/", "http://example.com/",
     "http:///example.com/", "http:////example.com/"].each do |input|
      assert_equal("example.com", split(input)[HOST], input)
    end
  end

  def test_split_special_authority_treats_backslash_as_slash
    ["http:\\\\example.com/", "http:/\\example.com/", "http:\\/example.com/",
     "http:\\example.com/"].each do |input|
      assert_equal("example.com", split(input)[HOST], input)
    end
  end

  def test_split_ignoring_slashes_applies_to_every_special_scheme
    %w[https ws wss ftp].each do |scheme|
      assert_equal("example.com", split("#{scheme}:example.com/")[HOST], scheme)
      assert_equal("example.com", split("#{scheme}:\\\\example.com/")[HOST], scheme)
    end
  end

  def test_split_non_special_needs_exactly_two_slashes_for_authority
    assert_equal([nil, "/host/x"], split("foo:/host/x").values_at(HOST, PATH))
    assert_equal(["", "/x"], split("foo:///x").values_at(HOST, PATH))
    assert_equal(["host", "/x"], split("foo://host/x").values_at(HOST, PATH))
  end

  def test_split_non_special_does_not_treat_backslash_as_slash
    assert_equal([nil, "\\\\host"], split("foo:\\\\host").values_at(HOST, OPAQUE))
    assert_equal([nil, "/\\host"], split("foo:/\\host").values_at(HOST, PATH))
  end

  def test_split_special_authority_ends_at_slash_question_hash_or_backslash
    %w[/ ? # \\].each do |c|
      assert_equal("host", split("http://host#{c}x")[HOST], c)
    end
  end

  def test_split_non_special_authority_ends_at_slash_question_or_hash
    %w[/ ? #].each do |c|
      assert_equal("host", split("foo://host#{c}x")[HOST], c)
    end
  end

  def test_split_authority_at_end_of_input
    assert_equal("host", split("http://host")[HOST])
    assert_equal("host", split("foo://host")[HOST])
  end

  def test_split_userinfo
    assert_equal(["user:pass", "host"], split("http://user:pass@host/").values_at(USERINFO, HOST))
  end

  def test_split_userinfo_username_only
    assert_equal("user", split("http://user@host/")[USERINFO])
  end

  def test_split_userinfo_empty_password_is_dropped
    assert_equal("user", split("http://user:@host/")[USERINFO])
  end

  def test_split_userinfo_password_only
    assert_equal(":pass", split("http://:pass@host/")[USERINFO])
  end

  def test_split_userinfo_empty_is_nil
    assert_nil(split("http://@host/")[USERINFO])
    assert_nil(split("http://:@host/")[USERINFO])
  end

  def test_split_userinfo_splits_at_last_at_sign
    # Every "@" but the last one belongs to the userinfo, as "%40".
    assert_equal(["a%40b", "host"], split("http://a@b@host/").values_at(USERINFO, HOST))
    assert_equal("a%40b%40c", split("http://a@b@c@host/")[USERINFO])
  end

  def test_split_userinfo_splits_password_at_first_colon
    assert_equal("a%40b:c", split("http://a@b:c@host/")[USERINFO])
  end

  def test_split_userinfo_in_non_special_url
    assert_equal(["user:pass", "host"], split("foo://user:pass@host/").values_at(USERINFO, HOST))
  end

  def test_split_at_sign_after_authority_is_not_userinfo
    ["http://host/a@b", "http://host?a@b", "http://host#a@b"].each do |input|
      assert_equal([nil, "host"], split(input).values_at(USERINFO, HOST), input)
    end
  end

  def test_split_backslash_ends_special_authority_before_at_sign
    assert_equal([nil, "user"], split("http://user\\@host/").values_at(USERINFO, HOST))
  end

  def test_split_host_and_port
    assert_equal(["host", "8080"], split("http://host:8080/").values_at(HOST, PORT))
    assert_equal(["host", "8080"], split("http://u:p@host:8080/").values_at(HOST, PORT))
  end

  def test_split_without_port
    assert_nil(split("http://host/")[PORT])
  end

  def test_split_colon_inside_brackets_is_not_port_delimiter
    assert_equal(["[::1]", "8080"], split("http://[::1]:8080/").values_at(HOST, PORT))
    assert_equal(["[::1]", nil], split("http://[::1]/").values_at(HOST, PORT))
  end

  def test_split_brackets_in_userinfo_do_not_affect_port
    assert_equal(["u%5B", "host", "8080"], split("http://u[@host:8080/").values_at(USERINFO, HOST, PORT))
  end

  def test_split_special_url_needs_host
    ["http://", "http:///", "http:", "http:/", "http://?q", "http://#f", "http:\\\\"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_userinfo_without_host_fails
    ["http://user@/", "http://@/", "http://user@", "http://u:p@", "foo://@", "foo://user@/"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_port_without_host_fails
    ["http://:80/", "foo://:80/", "http://u@:80/"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_non_special_url_may_have_empty_host
    assert_equal("", split("foo://")[HOST])
    assert_equal("", split("foo:///")[HOST])
    assert_equal("", split("foo://?q")[HOST])
  end

  def test_split_file_host_may_be_empty
    assert_equal(["", "/tmp/a"], split("file:///tmp/a").values_at(HOST, PATH))
    assert_equal(["host", "/a"], split("file://host/a").values_at(HOST, PATH))
    assert_equal(["host", "/a"], split("file:\\\\host/a").values_at(HOST, PATH))
    assert_equal(["", "/a"], split("file:/a").values_at(HOST, PATH))
  end

  # --- host: domain -------------------------------------------------
  # https://url.spec.whatwg.org/#concept-host-parser
  # https://url.spec.whatwg.org/#concept-domain-to-ascii

  def test_split_domain_is_ascii_lowercased
    assert_equal("example.com", split("http://EXAMPLE.COM/")[HOST])
    assert_equal("example.com", split("http://ExAmPlE.cOm/")[HOST])
  end

  def test_split_domain_is_percent_decoded
    assert_equal("example.com", split("http://ex%61mple.com/")[HOST])
    assert_equal("example.com", split("http://ex%41mple.com/")[HOST])
    assert_equal("example.com", split("http://example%2ecom/")[HOST])
    assert_equal("example.com", split("http://example%2Ecom/")[HOST])
  end

  def test_split_domain_percent_decoded_to_forbidden_code_point_fails
    %w[%25 %2F %20 %00 %3A %40 %3C %7C %7F %01].each do |encoded|
      assert_raise(URI::InvalidURIError, encoded) { split("http://a#{encoded}b/") }
    end
  end

  def test_split_domain_with_invalid_percent_sequence_fails
    # "%" not followed by two hex digits is left alone, and "%" is a
    # forbidden domain code point.
    ["http://a%zzb/", "http://a%/", "http://a%4/", "http://a%4g/"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_domain_with_forbidden_code_point_fails
    ["\x00", " ", "<", ">", "[", "]", "^", "|", "%", "\x01", "\x1F", "\x7F"].each do |c|
      assert_raise(URI::InvalidURIError, c.dump) { split("http://a#{c}b/") }
    end
  end

  def test_split_domain_code_point_boundaries
    # U+0020 SPACE and U+007F DELETE are forbidden; U+0021 "!" and U+007E
    # "~" next to them are not.
    assert_equal("a!b", split("http://a!b/")[HOST])
    assert_equal("a~b", split("http://a~b/")[HOST])
  end

  def test_split_domain_allows_other_ascii_punctuation
    assert_equal("a$&'()*+,;=_-b", split("http://a$&'()*+,;=_-b/")[HOST])
  end

  def test_split_domain_with_empty_labels
    assert_equal(".", split("http://./")[HOST])
    assert_equal("..", split("http://../")[HOST])
    assert_equal("a..b", split("http://a..b/")[HOST])
    assert_equal("example.com.", split("http://example.com./")[HOST])
  end

  def test_split_domain_rules_apply_to_every_special_scheme
    %w[https ws wss ftp].each do |scheme|
      assert_equal("example.com", split("#{scheme}://EX%41MPLE.com/")[HOST], scheme)
      assert_raise(URI::InvalidURIError, scheme) { split("#{scheme}://a b/") }
    end
  end

  def test_split_ascii_xn_label_is_lowercased_without_validation
    # The domain parser returns an ASCII domain lowercased (beStrict is
    # false), even when an "xn--" label is not valid Punycode.
    assert_equal("xn--9ca.example", split("http://XN--9CA.example/")[HOST])
    assert_equal("xn--", split("http://xn--/")[HOST])
    assert_equal("a.xn--pokxncvks", split("http://a.XN--pokxncvks/")[HOST])
  end

  # https://url.spec.whatwg.org/#concept-domain-to-ascii

  def test_split_non_ascii_domain_to_ascii
    assert_equal("xn--9ca.example", split("http://\u{E9}.example/")[HOST])
    assert_equal("xn--wgv71a119e.jp", split("http://\u{65E5}\u{672C}\u{8A9E}.jp/")[HOST])
  end

  def test_split_percent_encoded_non_ascii_domain_to_ascii
    assert_equal("xn--9ca.example", split("http://%C3%A9.example/")[HOST])
    assert_equal("xn--9ca.example", split("http://%c3%a9.example/")[HOST])
  end

  def test_split_non_ascii_domain_mapped_to_ascii
    assert_equal("example.com", split("http://\u{FF25}\u{FF38}\u{FF21}\u{FF2D}\u{FF30}\u{FF2C}\u{FF25}.com/")[HOST])
    assert_equal("example.com", split("http://ex\u{AD}ample.com/")[HOST])
    assert_equal("example.com", split("http://ex%C2%ADample.com/")[HOST])
    assert_equal("example.com", split("http://example\u{3002}com/")[HOST])
  end

  def test_split_non_ascii_domain_failure
    [
      "http://\u{FFFD}/",         # disallowed
      "http://a\u{200C}b/",       # ZWNJ without context
      "http://\u{301}a/",         # leading combining mark
      "http://a\u{5D0}/",         # Bidi Rule
      "http://xn--a.\u{E9}/",     # "xn--" label decoding to U+0080
      "http://xn--a-!.\u{E9}/",   # invalid Punycode
    ].each do |input|
      assert_raise(URI::InvalidURIError, input.dump) { split(input) }
    end
  end

  def test_split_domain_not_valid_utf8_fails
    ["http://%FF/", "http://a%C3/", "http://%C3%28/"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_non_ascii_domain_mapped_to_empty_fails
    assert_raise(URI::InvalidURIError) { split("http://\u{AD}/") }
    assert_raise(URI::InvalidURIError) { split("http://%C2%AD/") }
  end

  def test_split_non_ascii_domain_mapped_to_forbidden_code_point_fails
    # U+FF05 FULLWIDTH PERCENT SIGN maps to "%".
    assert_raise(URI::InvalidURIError) { split("http://a\u{FF05}b/") }
  end

  def test_split_non_ascii_domain_ending_in_a_number_is_ipv4
    assert_equal("127.0.0.1", split("http://\u{FF11}\u{FF12}\u{FF17}.0.0.1/")[HOST])
    assert_equal("127.0.0.1", split("http://127\u{3002}0.0.1/")[HOST])
  end

  # Before Ruby 4.0, a require in a non-main Ractor is not safe, so the
  # Unicode data is loaded in the main Ractor first there.
  def test_split_non_ascii_domain_in_a_ractor
    omit "Ractor is not available" unless defined?(Ractor)
    assert_separately(%w[-W0], <<~'RUBY')
      require "uri"
      URI::WHATWG_Parser.load_unicode_data if (RUBY_VERSION.split(".").map(&:to_i) <=> [4, 0]) < 0
      r = Ractor.new { URI::WHATWG_PARSER.parse("http://e\u{301}.example/").host }
      assert_equal("xn--9ca.example", r.respond_to?(:value) ? r.value : r.take)
    RUBY
  end

  def test_split_non_ascii_domain_in_a_ractor_after_the_main_ractor
    omit "Ractor is not available" unless defined?(Ractor)
    assert_separately(%w[-W0], <<~'RUBY')
      require "uri"
      URI::WHATWG_PARSER.parse("http://\u{65E5}.jp/")
      r = Ractor.new { URI::WHATWG_PARSER.parse("http://e\u{301}.example/").host }
      assert_equal("xn--9ca.example", r.respond_to?(:value) ? r.value : r.take)
    RUBY
  end

  def test_split_ascii_url_in_a_ractor_without_unicode_data
    omit "Ractor is not available" unless defined?(Ractor)
    assert_separately(%w[-W0], <<~'RUBY')
      require "uri"
      r = Ractor.new { URI::WHATWG_PARSER.parse("http://EXAMPLE.com/a/../b").to_s }
      assert_equal("http://example.com/b", r.respond_to?(:value) ? r.value : r.take)
      assert_false(URI::WHATWG_Parser.const_defined?(:IDNA, false))
    RUBY
  end

  # The first use in a non-main Ractor before Ruby 4.0 would require the
  # data there, so it raises Ractor::UnsafeError instead.
  def test_split_non_ascii_domain_first_in_a_ractor_before_ruby_4_0
    omit "Ractor is not available" unless defined?(Ractor)
    assert_separately(%w[-W0], <<~'RUBY')
      require "uri"
      before_4_0 = (RUBY_VERSION.split(".").map(&:to_i) <=> [4, 0]) < 0
      Thread.report_on_exception = false
      r = Ractor.new { Thread.current.report_on_exception = false; URI::WHATWG_PARSER.parse("http://e\u{301}.example/").host }
      if before_4_0
        e = assert_raise(Ractor::RemoteError) { r.respond_to?(:value) ? r.value : r.take }
        assert_kind_of(Ractor::UnsafeError, e.cause)
        assert_match(/URI::WHATWG_Parser.load_unicode_data/, e.cause.message)
      else
        assert_equal("xn--9ca.example", r.respond_to?(:value) ? r.value : r.take)
      end
      # An ASCII domain with an A-label needs no Unicode data.
      r = Ractor.new { URI::WHATWG_PARSER.parse("http://xn--9ca.example/").host }
      assert_equal("xn--9ca.example", r.respond_to?(:value) ? r.value : r.take)
      # The main Ractor still loads it on first use.
      assert_equal("xn--9ca.example", URI::WHATWG_PARSER.parse("http://e\u{301}.example/").host)
    RUBY
  end

  # Before Ruby 4.0, concurrent Ractors processing non-ASCII strings can
  # corrupt memory even without uri (URI.encode_www_form_component of a
  # non-ASCII string crashes as well), so this runs on Ruby 4.0 or later.
  def test_split_non_ascii_domain_in_concurrent_ractors
    omit "Ractor is not available" unless defined?(Ractor)
    omit "Ractors before Ruby 4.0 are not stable enough" if (RUBY_VERSION.split(".").map(&:to_i) <=> [4, 0]) < 0
    assert_separately(%w[-W0], <<~'RUBY')
      require "uri"
      ractors = 8.times.map { Ractor.new { URI::WHATWG_PARSER.parse("http://e\u{301}.example/").host } }
      hosts = ractors.map { |r| r.respond_to?(:value) ? r.value : r.take }
      assert_equal(["xn--9ca.example"] * 8, hosts)
    RUBY
  end

  # The code and the Unicode data of IDNA are loaded on first use, so
  # require "uri" does not load them. A domain that is ASCII, even with
  # an A-label, needs neither.
  IDNA_FEATURES = <<~'RUBY'
    def idna_features
      $LOADED_FEATURES.grep(%r{/(?:uri/whatwg_parser/(?:idna|idna_data|punycode|nfc|nfc_tables)|unicode_normalize/normalize)\.rb\z})
        .map { |f| File.basename(f, ".rb") }.sort
    end
    ALL_IDNA_FEATURES = %w[idna idna_data nfc nfc_tables normalize punycode].freeze
  RUBY

  def test_idna_is_loaded_on_first_use
    assert_separately([], IDNA_FEATURES + <<~'RUBY')
      require "uri"
      assert_equal([], idna_features, "after require")
      assert_false(URI::WHATWG_Parser.const_defined?(:IDNA, false))
      URI::WHATWG_PARSER.parse("http://EXAMPLE.com/a")
      URI::WHATWG_PARSER.parse("http://xn--wgv71a119e.jp/")
      URI::WHATWG_PARSER.parse("http://XN--A.example/")
      URI::WHATWG_PARSER.parse("foo://\u{65E5}.jp/")
      assert_equal([], idna_features, "after ASCII domains and an opaque host")
      assert_equal("xn--wgv71a119e.jp", URI::WHATWG_PARSER.parse("http://\u{65E5}\u{672C}\u{8A9E}.jp/").host)
      assert_equal(ALL_IDNA_FEATURES, idna_features, "after a non-ASCII domain")
    RUBY
  end

  # A constant that a file defines before its end, which another thread
  # may see while the file is loaded, does not mean that it is loaded:
  # these tests define such a constant before the file is loaded.
  def test_idna_is_loaded_if_its_module_is_defined
    assert_separately([], IDNA_FEATURES + <<~'RUBY')
      require "uri"
      module URI; class WHATWG_Parser; module IDNA; end; end; end
      assert_equal("xn--wgv71a119e.jp", URI::WHATWG_PARSER.parse("http://\u{65E5}\u{672C}\u{8A9E}.jp/").host)
      assert_equal(ALL_IDNA_FEATURES, idna_features)
    RUBY
  end

  def test_idna_data_is_loaded_if_one_of_its_constants_is_defined
    assert_separately([], IDNA_FEATURES + <<~'RUBY')
      require "uri"
      require "uri/whatwg_parser/idna"
      URI::WHATWG_Parser::IDNA.const_set(:BIDI_NSM, /\p{Mn}/)
      URI::WHATWG_Parser::NFC.const_set(:COMPOSITION, {}.freeze)
      EnvUtil.suppress_warning { URI::WHATWG_Parser.load_unicode_data }
      assert_equal(ALL_IDNA_FEATURES, idna_features)
    RUBY
  end

  def test_idna_is_loaded_once
    assert_separately([], IDNA_FEATURES + <<~'RUBY')
      require "uri"
      URI::WHATWG_Parser.load_unicode_data
      loaded = idna_features
      $VERBOSE = true
      assert_warning("") do
        URI::WHATWG_Parser.load_unicode_data
        URI::WHATWG_PARSER.parse("http://\u{65E5}.jp/")
      end
      assert_equal(loaded, idna_features)
    RUBY
  end

  def test_idna_is_loaded_on_first_use_by_a_setter
    assert_separately([], IDNA_FEATURES + <<~'RUBY')
      require "uri"
      uri = URI::WHATWG_PARSER.parse("http://example.com/")
      uri.host = "\u{E9}"
      assert_equal(["http://xn--9ca/", ALL_IDNA_FEATURES], [uri.to_s, idna_features])
    RUBY
  end

  def test_load_unicode_data
    assert_separately([], IDNA_FEATURES + <<~'RUBY')
      require "uri"
      URI::WHATWG_Parser.load_unicode_data
      assert_equal(ALL_IDNA_FEATURES, idna_features)
      # Loading it again does nothing.
      URI::WHATWG_Parser.load_unicode_data
      assert_equal(ALL_IDNA_FEATURES, idna_features)
    RUBY
  end

  # A split of 300 code points takes a few milliseconds, long enough to
  # be measured 20 times instead of the 601 times without +rehearsal+.
  def test_split_non_ascii_domain_in_linear_time
    distinct = ->(n) { "http://" + (0x4E00...0x4E00 + n).map { |c| c.chr(Encoding::UTF_8) }.join + "/" }
    assert_linear_performance([300, 1_000, 3_000, 10_000], rehearsal: 20, pre: distinct) do |uri|
      split(uri)
    end
    # Bidi Rule and CONTEXTJ (ZWNJ between transparent marks).
    rtl = ->(n) { "http://" + "\u{5D0}\u{5B0}" * n + "." + "\u{628}\u{64B}\u{200C}\u{64B}\u{628}" * n + "/" }
    assert_linear_performance([300, 1_000, 3_000, 10_000], rehearsal: 20, pre: rtl) do |uri|
      split(uri)
    end
  end

  def test_split_non_ascii_domain_rules_apply_to_every_special_scheme
    %w[https ws wss ftp].each do |scheme|
      assert_equal("xn--9ca", split("#{scheme}://\u{E9}/")[HOST], scheme)
    end
    assert_equal("xn--9ca", split("file://\u{E9}/p")[HOST])
  end

  def test_split_bracketed_host_must_end_with_bracket
    ["http://[::1/", "http://[/", "http://[::1]x/", "foo://[::1/"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  # --- host: IPv4 ---------------------------------------------------
  # https://url.spec.whatwg.org/#ends-in-a-number-checker
  # https://url.spec.whatwg.org/#concept-ipv4-parser
  # https://url.spec.whatwg.org/#ipv4-number-parser
  # https://url.spec.whatwg.org/#concept-ipv4-serializer

  def host(input)
    split(input)[HOST]
  end

  def assert_ipv4_failure(*inputs)
    inputs.each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_ipv4_dotted_decimal
    assert_equal("192.168.0.1", host("http://192.168.0.1/"))
    assert_equal("0.0.0.0", host("http://0.0.0.0/"))
    assert_equal("255.255.255.255", host("http://255.255.255.255/"))
  end

  def test_split_ipv4_octal_and_hex_parts
    assert_equal("192.168.0.1", host("http://0300.0250.0.01/"))
    assert_equal("192.168.0.1", host("http://0xc0.0xA8.0X0.0x1/"))
    assert_equal("192.168.0.1", host("http://0xC0.0250.0.1/"))
  end

  def test_split_ipv4_number_prefix_only
    # "0x" alone is 0; "0" and "00" are 0.
    assert_equal("0.0.0.0", host("http://0x/"))
    assert_equal("0.0.0.0", host("http://0X/"))
    assert_equal("0.0.0.0", host("http://0/"))
    assert_equal("0.0.0.0", host("http://00/"))
    assert_equal("1.0.0.0", host("http://1.0x.0.00/"))
  end

  def test_split_ipv4_one_part
    assert_equal("192.168.0.1", host("http://3232235521/"))
    assert_equal("192.168.0.1", host("http://0xc0a80001/"))
  end

  def test_split_ipv4_two_parts
    # The last part fills the remaining three bytes.
    assert_equal("192.168.0.1", host("http://192.11010049/"))
  end

  def test_split_ipv4_three_parts
    # The last part fills the remaining two bytes.
    assert_equal("192.168.0.1", host("http://192.168.1/"))
  end

  def test_split_ipv4_trailing_dot_is_ignored_once
    assert_equal("1.2.3.4", host("http://1.2.3.4./"))
    assert_equal("0.0.0.1", host("http://1./"))
    # With two trailing dots the last label is still empty, so it does not
    # end in a number and is a domain.
    assert_equal("1.2.3.4..", host("http://1.2.3.4../"))
  end

  def test_split_ipv4_more_than_four_parts_fails
    assert_ipv4_failure("http://1.2.3.4.5/", "http://1.2.3.4.5./", "http://0.0.0.0.0/")
  end

  def test_split_ipv4_empty_part_fails
    assert_ipv4_failure("http://1..2/", "http://.1/", "http://1.2..3/")
  end

  def test_split_ipv4_non_last_part_boundaries
    assert_equal("255.0.0.0", host("http://255.0.0.0/"))
    assert_ipv4_failure("http://256.0.0.0/", "http://0.256.0.0/", "http://0.0.256.0/")
    assert_ipv4_failure("http://0x100.0.0.0/", "http://0400.0.0.0/")
  end

  def test_split_ipv4_last_part_boundaries
    assert_equal("0.0.0.255", host("http://0.0.0.255/"))
    assert_ipv4_failure("http://0.0.0.256/")

    assert_equal("1.2.255.255", host("http://1.2.65535/"))
    assert_ipv4_failure("http://1.2.65536/")

    assert_equal("1.255.255.255", host("http://1.16777215/"))
    assert_ipv4_failure("http://1.16777216/")

    assert_equal("255.255.255.255", host("http://4294967295/"))
    assert_equal("255.255.255.255", host("http://0xffffffff/"))
    assert_equal("255.255.255.255", host("http://037777777777/"))
    assert_ipv4_failure("http://4294967296/", "http://0x100000000/", "http://040000000000/")
  end

  def test_split_ipv4_huge_numbers_fail
    assert_ipv4_failure("http://99999999999999999999999999/", "http://1.2.3.99999999999999999999/",
                        "http://0x#{"f" * 100}/")
  end

  def test_split_ipv4_leading_zeros
    assert_equal("0.0.0.1", host("http://#{"0" * 1000}1/"))
    assert_equal("0.0.0.1", host("http://0x#{"0" * 1000}1/"))
  end

  def test_split_ipv4_invalid_digits_fail
    # "08" and "09" are octal; "+", "-", "_" and spaces are not digits.
    assert_ipv4_failure("http://08/", "http://09/", "http://1.08/", "http://0xg.1/", "http://0x0x1.1/",
                        "http://+1.2.3.4/", "http://-1.2.3.4/", "http://1_0.1/", "http://1e1.1/")
  end

  def test_split_ends_in_a_number_but_not_ipv4_fails
    assert_ipv4_failure("http://example.1/", "http://foo.09/", "http://foo.0x/", "http://example.1./",
                        "http://foo.0x1f/")
  end

  def test_split_not_ending_in_a_number_is_a_domain
    assert_equal("1.example", host("http://1.example/"))
    assert_equal("foo.0xg", host("http://foo.0xg/"))
    assert_equal("1.2.3.4a", host("http://1.2.3.4a/"))
    assert_equal("1..", host("http://1../"))
    assert_equal("0x1.example", host("http://0x1.example/"))
  end

  def test_split_ipv4_after_percent_decoding
    assert_equal("1.2.3.4", host("http://%31.%32.%33.%34/"))
    assert_equal("127.0.0.1", host("http://%30x7f.1/"))
  end

  def test_split_ipv4_for_every_special_scheme
    %w[https ws wss ftp].each do |scheme|
      assert_equal("127.0.0.1", host("#{scheme}://0x7f.1/"), scheme)
    end
  end

  def test_split_opaque_host_is_not_parsed_as_ipv4
    assert_equal("0x7f.1", host("foo://0x7f.1/"))
    assert_equal("1.2.3.08", host("foo://1.2.3.08/"))
  end

  def test_parse_serializes_ipv4_host
    assert_equal("http://127.0.0.1/", URI::WHATWG_PARSER.parse("http://0x7f.1/").to_s)
  end

  def test_split_ipv4_in_linear_time
    pre = ->(n) { "http://1.2.3." + "9" * n + "/" }
    assert_linear_performance((2..5).map { |i| 10**i }, pre: pre) do |uri|
      assert_raise(URI::InvalidURIError) { split(uri) }
    end
  end

  # --- host: IPv6 ---------------------------------------------------
  # https://url.spec.whatwg.org/#concept-ipv6-parser
  # https://url.spec.whatwg.org/#concept-ipv6-serializer

  def ipv6(address, scheme = "http")
    host("#{scheme}://[#{address}]/")
  end

  def assert_ipv6_failure(*addresses)
    addresses.each do |address|
      assert_raise(URI::InvalidURIError, address) { split("http://[#{address}]/") }
    end
  end

  def test_split_ipv6_loopback_and_unspecified
    assert_equal("[::1]", ipv6("::1"))
    assert_equal("[::1]", ipv6("0:0:0:0:0:0:0:1"))
    assert_equal("[::]", ipv6("::"))
    assert_equal("[::]", ipv6("0:0:0:0:0:0:0:0"))
  end

  def test_split_ipv6_full_address_is_kept
    assert_equal("[2001:db8:85a3:8d3:1319:8a2e:370:7348]", ipv6("2001:db8:85a3:8d3:1319:8a2e:370:7348"))
  end

  def test_split_ipv6_is_lowercased_without_leading_zeros
    assert_equal("[abcd::ef]", ipv6("ABCD::EF"))
    assert_equal("[1:db8::]", ipv6("0001:0db8::"))
    assert_equal("[ffff::]", ipv6("FFFF::"))
  end

  def test_split_ipv6_compression_position
    assert_equal("[1::]", ipv6("1::"))
    assert_equal("[::1:2]", ipv6("::1:2"))
    assert_equal("[1:2::3:4]", ipv6("1:2::3:4"))
    assert_equal("[::1:2:3:4:5:6]", ipv6("0:0:1:2:3:4:5:6"))
    assert_equal("[1:2:3:4:5:6::]", ipv6("1:2:3:4:5:6:0:0"))
  end

  def test_split_ipv6_compresses_longest_zero_run
    assert_equal("[1:0:0:2::3]", ipv6("1:0:0:2:0:0:0:3"))
    assert_equal("[1::2:0:0:3]", ipv6("1:0:0:0:2:0:0:3"))
  end

  def test_split_ipv6_compresses_first_of_equally_long_zero_runs
    assert_equal("[1::2:0:0:3:4]", ipv6("1:0:0:2:0:0:3:4"))
  end

  def test_split_ipv6_does_not_compress_single_zero
    assert_equal("[1:0:2:3:4:5:6:7]", ipv6("1:0:2:3:4:5:6:7"))
    assert_equal("[1:2:3:4:5:6:7:0]", ipv6("1:2:3:4:5:6:7::"))
    assert_equal("[0:1:2:3:4:5:6:7]", ipv6("::1:2:3:4:5:6:7"))
  end

  # The IPv6 serializer of the URL Standard, step by step.
  def serialized_ipv6(address)
    compress = nil
    longest = 1
    i = 0
    while i < 8
      j = i
      j += 1 while j < 8 && address[j] == 0
      if j - i > longest
        compress = i
        longest = j - i
      end
      i = j == i ? i + 1 : j
    end
    output = +""
    ignore0 = false
    8.times do |piece_index|
      next if ignore0 && address[piece_index] == 0
      ignore0 = false
      if compress == piece_index
        output << (piece_index == 0 ? "::" : ":")
        ignore0 = true
        next
      end
      output << address[piece_index].to_s(16)
      output << ":" unless piece_index == 7
    end
    output
  end

  def test_ipv6_serializer_follows_the_url_standard
    parser = URI::WHATWG_Parser.new
    rng = Random.new(22634)
    addresses = [Array.new(8, 0), Array.new(8, 0xffff), [0x2001, 0xdb8, 0, 0, 0, 0, 0, 1]]
    # Every piece zero or not, with values at the boundaries.
    (0...256).each do |bits|
      [1, 0xf, 0x10, 0xfff, 0x1000, 0xffff].each do |value|
        addresses << (0...8).map { |i| bits[i] == 1 ? 0 : value }
      end
    end
    5000.times { addresses << Array.new(8) { rng.rand(2).zero? ? 0 : rng.rand(0x10000) } }
    addresses.each do |address|
      assert_equal(serialized_ipv6(address), parser.__send__(:serialize_ipv6, address), address.inspect)
    end
  end

  def test_split_ipv6_piece_boundaries
    assert_equal("[1:2:3:4:5:6:7:ffff]", ipv6("1:2:3:4:5:6:7:ffff"))
    assert_ipv6_failure("10000::", "1:2:3:4:5:6:7:10000", "00000::")
  end

  def test_split_ipv6_piece_count_boundaries
    # 8 pieces, or fewer with "::".
    assert_ipv6_failure("1:2:3:4:5:6:7", "1:2:3:4:5:6:7:8:9", "1:2:3:4:5:6:7:8::", "::1:2:3:4:5:6:7:8")
  end

  def test_split_ipv6_invalid_colons_fail
    assert_ipv6_failure("", ":", ":1", "1:", "1::2::3", ":::", "::1::", "1:::2", "1:2:3:4:5:6:7:8:")
  end

  def test_split_ipv6_invalid_characters_fail
    assert_ipv6_failure("g::", "::1 ", "::1%25eth0", "%3A%3A1", "::-1", "\u00E9::")
  end

  def test_split_ipv6_embedded_ipv4
    assert_equal("[::ffff:102:304]", ipv6("::ffff:1.2.3.4"))
    assert_equal("[::102:304]", ipv6("::1.2.3.4"))
    assert_equal("[1:2:3:4:5:6:102:304]", ipv6("1:2:3:4:5:6:1.2.3.4"))
    assert_equal("[::]", ipv6("::0.0.0.0"))
  end

  def test_split_ipv6_embedded_ipv4_number_boundaries
    assert_equal("[::102:3ff]", ipv6("::1.2.3.255"))
    assert_equal("[::102:300]", ipv6("::1.2.3.0"))
    assert_ipv6_failure("::1.2.3.256", "::256.1.2.3")
  end

  def test_split_ipv6_embedded_ipv4_must_have_four_decimal_parts
    assert_ipv6_failure("::1.2.3", "::1.2.3.4.5", "::1.2..3", "::.1.2.3", "::1.2.3.", "::1.2.3.4x",
                        "::a.b.c.d", "::0x1.2.3.4", "::1.2.3.4:5")
  end

  def test_split_ipv6_embedded_ipv4_rejects_leading_zero
    assert_ipv6_failure("::1.2.3.04", "::01.2.3.4", "::1.2.3.00")
  end

  def test_split_ipv6_embedded_ipv4_position
    # The IPv4 address takes the last two pieces.
    assert_ipv6_failure("1:2:3:4:5:6:7:1.2.3.4", "1.2.3.4", "1.2.3.4::")
  end

  def test_split_ipv6_embedded_ipv4_number_too_long_fails
    # The leading hex piece is re-read as decimal.
    assert_ipv6_failure("::1234.1.2.3", "::12345.1.2.3")
  end

  def test_split_ipv6_in_non_special_url
    assert_equal("[::1]", ipv6("0:0::1", "foo"))
    assert_raise(URI::InvalidURIError) { split("foo://[x]/") }
  end

  def test_split_ipv6_with_port
    assert_equal(["[::1]", "8080"], split("http://[0::1]:8080/").values_at(HOST, PORT))
  end

  def test_parse_serializes_ipv6_host
    uri = URI::WHATWG_PARSER.parse("http://[0:0::1]/")
    assert_equal("http://[::1]/", uri.to_s)
    assert_equal("::1", uri.hostname)
  end

  # --- port ---------------------------------------------------------
  # https://url.spec.whatwg.org/#port-state

  def port(input)
    split(input)[PORT]
  end

  def assert_port_failure(*inputs)
    inputs.each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_split_port
    assert_equal("8080", port("http://h:8080/"))
    assert_equal("8080", port("http://u:p@h:8080/"))
  end

  def test_split_empty_port_is_nil
    assert_nil(port("http://h:/"))
    assert_nil(port("http://h:"))
    assert_nil(port("http://h:?q"))
    assert_nil(port("foo://h:/"))
  end

  def test_split_default_port_is_nil
    { "http" => 80, "https" => 443, "ws" => 80, "wss" => 443, "ftp" => 21 }.each do |scheme, default|
      assert_nil(port("#{scheme}://h:#{default}/"), scheme)
    end
  end

  def test_split_default_port_of_another_scheme_is_kept
    assert_equal("443", port("http://h:443/"))
    assert_equal("80", port("https://h:80/"))
    assert_equal("80", port("ftp://h:80/"))
    assert_equal("21", port("http://h:21/"))
  end

  def test_split_non_special_scheme_has_no_default_port
    assert_equal("80", port("foo://h:80/"))
    assert_equal("443", port("foo://h:443/"))
  end

  def test_split_port_leading_zeros_are_removed
    assert_equal("8080", port("http://h:0008080/"))
    assert_equal("80", port("foo://h:0080/"))
    assert_nil(port("http://h:00080/"))
    assert_equal("1", port("http://h:#{"0" * 1000}1/"))
    assert_equal("0", port("http://h:000/"))
  end

  def test_split_port_boundaries
    assert_equal("0", port("http://h:0/"))
    assert_equal("1", port("http://h:1/"))
    assert_equal("65535", port("http://h:65535/"))
    assert_port_failure("http://h:65536/", "http://h:99999/", "http://h:100000/", "foo://h:65536/")
  end

  def test_split_huge_port_fails
    assert_port_failure("http://h:#{"9" * 100}/", "http://h:1#{"0" * 100}/")
  end

  def test_split_port_must_be_digits
    assert_port_failure("http://h:8a/", "http://h:a/", "http://h:-1/", "http://h:+1/", "http://h: 1/",
                        "http://h:1 /", "http://h:1_0/", "http://h:0x10/", "http://h:1:2/", "http://h:1.0/",
                        "http://h:\uFF11/", "foo://h:8a/")
  end

  def test_split_port_ends_at_authority_end
    %w[/ ? #].each do |c|
      assert_equal("8080", port("http://h:8080#{c}x"), c)
      assert_equal("8080", port("foo://h:8080#{c}x"), c)
    end
    assert_equal("8080", port("http://h:8080\\x"))
  end

  def test_split_non_special_port_does_not_end_at_backslash
    assert_port_failure("foo://h:8080\\x")
  end

  def test_split_port_with_ipv6_host
    assert_equal("8080", port("http://[::1]:8080/"))
    assert_nil(port("http://[::1]:80/"))
  end

  def test_parse_port
    assert_equal(8080, URI::WHATWG_PARSER.parse("http://h:8080/").port)
    assert_equal("http://h:8080/", URI::WHATWG_PARSER.parse("http://h:08080/").to_s)
  end

  def test_parse_default_port_is_omitted
    uri = URI::WHATWG_PARSER.parse("http://h:80/")
    assert_equal("http://h/", uri.to_s)
    assert_equal(80, uri.port)
  end

  def test_split_port_in_linear_time
    pre = ->(n) { "http://h:" + "9" * n + "/" }
    assert_linear_performance((2..5).map { |i| 10**i }, pre: pre) do |uri|
      assert_raise(URI::InvalidURIError) { split(uri) }
    end
  end

  # --- query and fragment -------------------------------------------
  # https://url.spec.whatwg.org/#path-state
  # https://url.spec.whatwg.org/#query-state
  # https://url.spec.whatwg.org/#fragment-state
  # https://url.spec.whatwg.org/#cannot-be-a-base-url-path-state

  QUERY, FRAGMENT = 7, 8

  def test_split_query_and_fragment
    assert_equal(["/p", "q", "f"], split("http://h/p?q#f").values_at(PATH, QUERY, FRAGMENT))
  end

  def test_split_query_only
    assert_equal(["/p", "q", nil], split("http://h/p?q").values_at(PATH, QUERY, FRAGMENT))
  end

  def test_split_fragment_only
    assert_equal(["/p", nil, "f"], split("http://h/p#f").values_at(PATH, QUERY, FRAGMENT))
  end

  def test_split_empty_query_and_fragment_are_kept
    assert_equal(["", nil], split("http://h/p?").values_at(QUERY, FRAGMENT))
    assert_equal([nil, ""], split("http://h/p#").values_at(QUERY, FRAGMENT))
    assert_equal(["", ""], split("http://h/p?#").values_at(QUERY, FRAGMENT))
  end

  def test_split_question_mark_after_hash_is_part_of_fragment
    assert_equal([nil, "f?q"], split("http://h/p#f?q").values_at(QUERY, FRAGMENT))
  end

  def test_split_query_and_fragment_split_at_first_delimiter
    assert_equal("a?b", split("http://h/p?a?b")[QUERY])
    assert_equal("a#b", split("http://h/p#a#b")[FRAGMENT])
    assert_equal(["a?b", "c#d?e"], split("http://h/p?a?b#c#d?e").values_at(QUERY, FRAGMENT))
  end

  def test_split_query_and_fragment_right_after_host
    assert_equal(["h", "q", nil], split("http://h?q").values_at(HOST, QUERY, FRAGMENT))
    assert_equal(["h", nil, "f"], split("http://h#f").values_at(HOST, QUERY, FRAGMENT))
    assert_equal(["h", "8080", "q"], split("http://h:8080?q").values_at(HOST, PORT, QUERY))
  end

  def test_split_hash_ends_authority_before_at_sign
    assert_equal([nil, "u", "@host/"], split('http://u#@host/').values_at(USERINFO, HOST, FRAGMENT))
  end

  def test_split_backslash_in_query_and_fragment_is_kept
    assert_equal(["a\\b", "c\\d"], split("http://h/?a\\b#c\\d").values_at(QUERY, FRAGMENT))
  end

  def test_split_query_and_fragment_in_non_special_url
    assert_equal(["h", "/p", "q", "f"], split("foo://h/p?q#f").values_at(HOST, PATH, QUERY, FRAGMENT))
    assert_equal([nil, "/p", "q", "f"], split("foo:/p?q#f").values_at(HOST, PATH, QUERY, FRAGMENT))
    assert_equal(["", "q"], split("foo://?q").values_at(HOST, QUERY))
  end

  def test_split_query_and_fragment_in_file_url
    assert_equal(["/a", "q", "f"], split("file:///a?q#f").values_at(PATH, QUERY, FRAGMENT))
  end

  # An opaque URI keeps its query inside opaque, as URI::RFC3986_Parser
  # does, since URI::Generic does not serialize the query of an opaque URI.

  def test_split_opaque_path_with_query_and_fragment
    assert_equal(["bar?q", nil, "f"], split("foo:bar?q#f").values_at(OPAQUE, QUERY, FRAGMENT))
  end

  def test_split_opaque_path_with_fragment_containing_question_mark
    assert_equal(["bar", nil, "f?q"], split("foo:bar#f?q").values_at(OPAQUE, QUERY, FRAGMENT))
  end

  def test_split_opaque_path_with_empty_query_and_fragment
    assert_equal(["bar?", nil, ""], split("foo:bar?#").values_at(OPAQUE, QUERY, FRAGMENT))
  end

  def test_split_empty_opaque_path_with_query_or_fragment
    assert_equal(["?q", nil], split("foo:?q").values_at(OPAQUE, FRAGMENT))
    assert_equal(["", "f"], split("foo:#f").values_at(OPAQUE, FRAGMENT))
  end

  def test_split_opaque_path_space_before_query_or_fragment_is_encoded
    # Only the space right before "?" or "#" is encoded, so it survives
    # the stripping of trailing spaces when the URL is reparsed.
    assert_equal("a%20?q", split("foo:a ?q")[OPAQUE])
    assert_equal("a %20", split("foo:a  #f")[OPAQUE])
    assert_equal("a  %20?", split("foo:a   ?")[OPAQUE])
  end

  def test_split_opaque_path_other_spaces_are_kept
    assert_equal("a  b?q", split("foo:a  b?q")[OPAQUE])
    assert_equal("a b", split("foo:a b")[OPAQUE])
  end

  def test_split_opaque_path_trailing_spaces_are_stripped
    # by the preprocessing, as they are at the end of the input.
    assert_equal("a", split("foo:a  ")[OPAQUE])
  end

  def test_split_space_in_query_or_fragment_of_opaque_url_uses_their_encode_sets
    # The "%20" rule for the opaque path does not apply; the query and
    # fragment percent-encode sets do.
    assert_equal("a?%20b", split("foo:a? b")[OPAQUE])
    assert_equal("%20b", split("foo:a# b")[FRAGMENT])
  end

  def test_parse_round_trip_with_query_and_fragment
    %w[http://h/p?q#f http://h/p?# foo:bar?q#f foo:bar?# foo://h/p?q#f].each do |input|
      assert_equal(input, URI::WHATWG_PARSER.parse(input).to_s, input)
    end
  end

  def test_parse_query_and_fragment
    uri = URI::WHATWG_PARSER.parse("http://h/p?q#f")
    assert_equal(["q", "f"], [uri.query, uri.fragment])
  end

  # --- path ---------------------------------------------------------
  # https://url.spec.whatwg.org/#path-start-state
  # https://url.spec.whatwg.org/#path-state
  # https://url.spec.whatwg.org/#single-dot-path-segment
  # https://url.spec.whatwg.org/#double-dot-path-segment
  # https://url.spec.whatwg.org/#url-serializing (the "/." prefix)

  def path(input)
    split(input)[PATH]
  end

  def test_split_special_empty_path_is_slash
    assert_equal("/", path("http://h"))
    assert_equal("/", path("http://h?q"))
    assert_equal("/", path("http://h#f"))
    assert_equal("/", path("http://h:8080"))
  end

  def test_split_special_path
    assert_equal("/", path("http://h/"))
    assert_equal("/a/b", path("http://h/a/b"))
    assert_equal("/a/b/", path("http://h/a/b/"))
  end

  def test_split_special_path_treats_backslash_as_slash
    assert_equal("/a/b", path("http://h\\a\\b"))
    assert_equal("/a/b/c", path("http://h/a\\b/c"))
    assert_equal("/", path("http://h\\"))
  end

  def test_split_path_keeps_empty_segments
    assert_equal("//a//b", path("http://h//a//b"))
    assert_equal("///", path("http://h///"))
  end

  def test_split_single_dot_segments_are_removed
    assert_equal("/a/b", path("http://h/a/./b"))
    assert_equal("/a", path("http://h/./a"))
    assert_equal("/a/", path("http://h/a/./"))
    assert_equal("/a/b", path("http://h/a/././b"))
  end

  def test_split_trailing_single_dot_keeps_slash
    assert_equal("/a/", path("http://h/a/."))
    assert_equal("/", path("http://h/."))
  end

  def test_split_double_dot_segments_remove_previous_segment
    assert_equal("/a/c", path("http://h/a/b/../c"))
    assert_equal("/", path("http://h/a/../"))
    assert_equal("/c", path("http://h/a/b/../../c"))
  end

  def test_split_trailing_double_dot_keeps_slash
    assert_equal("/a/", path("http://h/a/b/.."))
    assert_equal("/", path("http://h/a/.."))
    assert_equal("/", path("http://h/.."))
  end

  def test_split_double_dot_does_not_go_above_root
    assert_equal("/a", path("http://h/../a"))
    assert_equal("/a", path("http://h/../../a"))
    assert_equal("/", path("http://h/a/../../.."))
  end

  def test_split_double_dot_removes_empty_segment
    assert_equal("/a/", path("http://h/a//.."))
    assert_equal("//b", path("http://h//a/../b"))
  end

  def test_split_percent_encoded_single_dot
    assert_equal("/a/b", path("http://h/a/%2e/b"))
    assert_equal("/a/b", path("http://h/a/%2E/b"))
    assert_equal("/a/", path("http://h/a/%2e"))
  end

  def test_split_percent_encoded_double_dot
    [".%2e", "%2e.", "%2e%2e", ".%2E", "%2E.", "%2E%2E", "%2e%2E"].each do |dots|
      assert_equal("/a/c", path("http://h/a/b/#{dots}/c"), dots)
      assert_equal("/a/", path("http://h/a/b/#{dots}"), dots)
    end
  end

  def test_split_segments_that_only_resemble_dots_are_kept
    ["...", "a.", ".a", "..a", "a..", "%2e%2e%2e", "%2", "%2ex", "%2f", "%252e"].each do |segment|
      assert_equal("/#{segment}/b", path("http://h/#{segment}/b"), segment)
    end
  end

  def test_split_dot_segments_with_backslash_in_special_url
    assert_equal("/b", path("http://h/a\\..\\b"))
    assert_equal("/a/", path("http://h/a\\."))
  end

  def test_split_dot_segments_before_query_and_fragment
    assert_equal(["/", "q"], split("http://h/a/..?q").values_at(PATH, QUERY))
    assert_equal(["/a/", "f"], split("http://h/a/.#f").values_at(PATH, FRAGMENT))
    assert_equal(["/a/", "q"], split("http://h/a/%2e?q").values_at(PATH, QUERY))
  end

  def test_split_dot_segments_in_every_special_scheme
    %w[https ws wss ftp].each do |scheme|
      assert_equal("/b", path("#{scheme}://h/a/../b"), scheme)
      assert_equal("/", path("#{scheme}://h"), scheme)
    end
  end

  def test_split_non_special_empty_path_stays_empty
    assert_equal("", path("foo://h"))
    assert_equal("", path("foo://h?q"))
    assert_equal("/", path("foo://h/"))
  end

  def test_split_non_special_dot_segments
    assert_equal("/b", path("foo://h/a/../b"))
    assert_equal("/a/b", path("foo:/a/./b"))
    assert_equal("/", path("foo:/a/.."))
    assert_equal("/a/", path("foo:/a/."))
    assert_equal("/b", path("foo:/%2e%2e/b"))
  end

  def test_split_non_special_does_not_treat_backslash_as_separator
    assert_equal("/a\\..\\b", path("foo://h/a\\..\\b"))
    assert_equal("/a/..\\b", path("foo://h/a/..\\b"))
  end

  def test_split_hostless_path_starting_with_two_slashes_gets_dot_prefix
    assert_equal("/.//p", path("foo:/..//p"))
    assert_equal("/.//p", path("foo:/.//p"))
    assert_equal("/.//p", path("foo:/a/..//p"))
    assert_equal("/.//", path("foo:/.//"))
  end

  def test_split_no_dot_prefix_when_not_needed
    assert_equal("/", path("foo:/./"))
    assert_equal("/p", path("foo:/./p"))
    assert_equal("//p", path("foo://h/..//p"))
    assert_equal("//p", path("foo:///..//p"))
  end

  def test_parse_dot_prefix_round_trips
    uri = URI::WHATWG_PARSER.parse("foo:/..//p")
    assert_equal("foo:/.//p", uri.to_s)
    assert_equal("foo:/.//p", URI::WHATWG_PARSER.parse(uri.to_s).to_s)
  end

  def test_split_file_path_dot_segments
    assert_equal("/b", path("file:///a/../b"))
    assert_equal("/b", path("file:/a/../b"))
  end

  def test_split_path_in_linear_time
    pre = ->(n) { "http://h" + "/a/.." * n + "/b" }
    assert_linear_performance((1..4).map { |i| 10**i }, pre: pre) do |uri|
      split(uri)
    end
  end

  # --- percent-encoding ---------------------------------------------
  # https://url.spec.whatwg.org/#percent-encoded-bytes

  # Printable ASCII other than alphanumerics, including the space.
  PUNCTUATION = (0x20..0x7E).map(&:chr).grep(/[^A-Za-z0-9]/).freeze

  # Returns the punctuation characters that the block, given "a<c>b",
  # percent-encodes, checking that each one comes back as "a%XXb".
  def encoded_characters(component)
    PUNCTUATION.reject { |c| yield(c) == "a#{c}b" }.each do |c|
      assert_equal("a%%%02Xb" % c.ord, yield(c), "#{component} #{c.inspect}")
    end
  end

  def test_split_fragment_percent_encode_set
    encoded = encoded_characters("fragment") { |c| split("http://h/#a#{c}b")[FRAGMENT] }
    assert_equal([" ", '"', "<", ">", "`"], encoded)
  end

  def test_split_special_query_percent_encode_set
    # "#" never reaches the query; it starts the fragment.
    encoded = encoded_characters("query") { |c| c == "#" ? "a#b" : split("http://h/?a#{c}b")[QUERY] }
    assert_equal([" ", '"', "'", "<", ">"], encoded)
  end

  def test_split_non_special_query_percent_encode_set
    encoded = encoded_characters("query") { |c| c == "#" ? "a#b" : split("foo://h/?a#{c}b")[QUERY] }
    assert_equal([" ", '"', "<", ">"], encoded)
  end

  def test_split_path_percent_encode_set
    # "/" separates segments, "?" and "#" end the path; "." and "%" are
    # never encoded.
    encoded = encoded_characters("path") do |c|
      %w[/ ? #].include?(c) ? "a#{c}b" : split("foo://h/a#{c}b")[PATH].delete_prefix("/")
    end
    assert_equal([" ", '"', "<", ">", "^", "`", "{", "}"], encoded)
  end

  def test_split_userinfo_percent_encode_set
    # "/", "?", "#" end the authority; "@" and ":" are delimiters here.
    encoded = encoded_characters("userinfo") do |c|
      %w[/ ? # @ :].include?(c) ? "a#{c}b" : split("foo://a#{c}b@h/")[USERINFO]
    end
    assert_equal([" ", '"', ";", "<", "=", ">", "[", "\\", "]", "^", "`", "{", "|", "}"], encoded)
  end

  def test_split_opaque_path_keeps_printable_ascii
    PUNCTUATION.each do |c|
      next if %w[? #].include?(c)
      opaque = split("foo:a#{c}b")[OPAQUE]
      assert_equal("a#{c}b", opaque, c.inspect)
    end
  end

  def test_split_percent_encodes_c0_controls_and_delete
    ["\x01", "\x1F", "\x7F"].each do |c|
      expected = "a%%%02Xb" % c.ord
      assert_equal("/#{expected}", split("http://h/a#{c}b")[PATH], c.dump)
      assert_equal(expected, split("http://h/?a#{c}b")[QUERY], c.dump)
      assert_equal(expected, split("http://h/#a#{c}b")[FRAGMENT], c.dump)
      assert_equal(expected, split("http://a#{c}b@h/")[USERINFO], c.dump)
      assert_equal(expected, split("foo:a#{c}b")[OPAQUE], c.dump)
    end
  end

  def test_split_percent_encodes_null
    assert_equal("/a%00b", split("http://h/a\x00b")[PATH])
    assert_equal("a%00b", split("foo:a\x00b")[OPAQUE])
  end

  def test_split_percent_encodes_non_ascii_as_utf8
    {
      "\u0080" => "%C2%80",
      "\u00E9" => "%C3%A9",
      "\u3042" => "%E3%81%82",
      "\u{1F600}" => "%F0%9F%98%80",
    }.each do |c, encoded|
      assert_equal("/#{encoded}", split("http://h/#{c}")[PATH], c)
      assert_equal(encoded, split("http://h/?#{c}")[QUERY], c)
      assert_equal(encoded, split("http://h/##{c}")[FRAGMENT], c)
      assert_equal(encoded, split("http://#{c}@h/")[USERINFO], c)
      assert_equal(encoded, split("foo:#{c}")[OPAQUE], c)
    end
  end

  def test_split_keeps_percent_encoded_and_stray_percent_signs
    ["%41", "%zz", "%", "%4"].each do |s|
      assert_equal("/#{s}", split("http://h/#{s}")[PATH], s)
      assert_equal(s, split("http://h/?#{s}")[QUERY], s)
      assert_equal(s, split("http://h/##{s}")[FRAGMENT], s)
      assert_equal(s, split("http://#{s}@h/")[USERINFO], s)
      assert_equal(s, split("foo:#{s}")[OPAQUE], s)
    end
  end

  def test_split_encodes_username_and_password_separately
    # Only the first ":" separates them; later ones are encoded.
    assert_equal("u:a%3Ab", split("http://u:a:b@h/")[USERINFO])
    assert_equal("a%20b:c%20d", split("http://a b:c d@h/")[USERINFO])
  end

  def test_split_encodes_userinfo_with_at_sign_kept_as_percent_40
    assert_equal("a%40b%20c", split("http://a@b c@h/")[USERINFO])
  end

  def test_split_encoded_path_is_not_a_dot_segment
    assert_equal("/a/.%20/b", path("http://h/a/.%20/b"))
    assert_equal("/a/.%20/b", path("http://h/a/. /b"))
    assert_equal("/a/%E3%80%82/b", path("http://h/a/\u3002/b"))
  end

  def test_split_special_query_quote_differs_from_non_special
    assert_equal("%27", split("ws://h/?'")[QUERY])
    assert_equal("'", split("foo:/?'")[QUERY])
  end

  def test_parse_percent_encoded_round_trip
    uri = URI::WHATWG_PARSER.parse("http://u s@h/a b?c d#e f")
    assert_equal("http://u%20s@h/a%20b?c%20d#e%20f", uri.to_s)
    assert_equal(uri.to_s, URI::WHATWG_PARSER.parse(uri.to_s).to_s)
  end

  def test_split_percent_encode_in_linear_time
    pre = ->(n) { "http://h/" + "\u00E9" * n + "?" + "\u00E9" * n + "#" + "\u00E9" * n }
    assert_linear_performance((1..4).map { |i| 10**i }, pre: pre) do |uri|
      split(uri)
    end
  end

  # --- relative references ------------------------------------------
  # https://url.spec.whatwg.org/#no-scheme-state
  # https://url.spec.whatwg.org/#special-relative-or-authority-state
  # https://url.spec.whatwg.org/#relative-state
  # https://url.spec.whatwg.org/#relative-slash-state

  RFC3986_BASE = "http://a/b/c/d;p?q"

  def join(*uris)
    URI::WHATWG_PARSER.join(*uris).to_s
  end

  def test_join_rfc3986_normal_examples
    # RFC 3986, 5.4.1, except that "g:h" is left out (another scheme).
    {
      "g" => "http://a/b/c/g",
      "./g" => "http://a/b/c/g",
      "g/" => "http://a/b/c/g/",
      "/g" => "http://a/g",
      "//g" => "http://g/",
      "?y" => "http://a/b/c/d;p?y",
      "g?y" => "http://a/b/c/g?y",
      "#s" => "http://a/b/c/d;p?q#s",
      "g#s" => "http://a/b/c/g#s",
      "g?y#s" => "http://a/b/c/g?y#s",
      ";x" => "http://a/b/c/;x",
      "g;x" => "http://a/b/c/g;x",
      "g;x?y#s" => "http://a/b/c/g;x?y#s",
      "" => "http://a/b/c/d;p?q",
      "." => "http://a/b/c/",
      "./" => "http://a/b/c/",
      ".." => "http://a/b/",
      "../" => "http://a/b/",
      "../g" => "http://a/b/g",
      "../.." => "http://a/",
      "../../" => "http://a/",
      "../../g" => "http://a/g",
    }.each do |rel, expected|
      assert_equal(expected, join(RFC3986_BASE, rel), rel)
    end
  end

  def test_join_rfc3986_abnormal_examples
    # RFC 3986, 5.4.2. "http:g" differs: the URL Standard resolves a
    # special scheme equal to the base's as a relative reference.
    {
      "../../../g" => "http://a/g",
      "../../../../g" => "http://a/g",
      "/./g" => "http://a/g",
      "/../g" => "http://a/g",
      "g." => "http://a/b/c/g.",
      ".g" => "http://a/b/c/.g",
      "g.." => "http://a/b/c/g..",
      "..g" => "http://a/b/c/..g",
      "./../g" => "http://a/b/g",
      "./g/." => "http://a/b/c/g/",
      "g/./h" => "http://a/b/c/g/h",
      "g/../h" => "http://a/b/c/h",
      "g;x=1/./y" => "http://a/b/c/g;x=1/y",
      "g;x=1/../y" => "http://a/b/c/y",
      "g?y/./x" => "http://a/b/c/g?y/./x",
      "g?y/../x" => "http://a/b/c/g?y/../x",
      "g#s/./x" => "http://a/b/c/g#s/./x",
      "g#s/../x" => "http://a/b/c/g#s/../x",
      "http:g" => "http://a/b/c/g",
    }.each do |rel, expected|
      assert_equal(expected, join(RFC3986_BASE, rel), rel)
    end
  end

  def test_join_same_special_scheme_is_relative
    assert_equal("http://a/b/c/g", join(RFC3986_BASE, "HTTP:g"))
    assert_equal("http://a/g", join(RFC3986_BASE, "http:/g"))
    assert_equal("http://g/", join(RFC3986_BASE, "http://g"))
    assert_equal("http://g/", join(RFC3986_BASE, "http:\\\\g"))
    assert_equal("http://a/b/c/d;p?y", join(RFC3986_BASE, "http:?y"))
  end

  def test_join_other_special_scheme_is_absolute
    assert_equal("https://g/", join(RFC3986_BASE, "https:g"))
    assert_equal("ws://g/", join(RFC3986_BASE, "ws:/g"))
  end

  def test_join_non_special_scheme_is_absolute
    assert_equal("g:h", join(RFC3986_BASE, "g:h"))
    assert_equal("c:/foo", join(RFC3986_BASE, "c:/foo"))
  end

  def test_join_backslash_in_special_relative_reference
    assert_equal("http://a/g", join(RFC3986_BASE, "\\g"))
    assert_equal("http://g/", join(RFC3986_BASE, "\\\\g"))
    assert_equal("http://g/", join(RFC3986_BASE, "/\\g"))
    assert_equal("http://g/", join(RFC3986_BASE, "\\/g"))
    assert_equal("http://a/b/c/g/h", join(RFC3986_BASE, "g\\h"))
  end

  def test_join_network_path_skips_extra_slashes_for_special
    assert_equal("http://g/", join(RFC3986_BASE, "///g"))
    assert_equal("http://u@g:8080/x", join(RFC3986_BASE, "//u@g:8080/x"))
  end

  def test_join_network_path_without_host_fails_for_special
    ["//", "///", "\\\\"].each do |rel|
      assert_raise(URI::InvalidURIError, rel) { join(RFC3986_BASE, rel) }
    end
  end

  def test_join_keeps_base_userinfo_and_port
    assert_equal("http://u:p@a:8080/c", join("http://u:p@a:8080/b", "c"))
    assert_equal("http://u:p@a:8080/c", join("http://u:p@a:8080/b", "/c"))
  end

  def test_join_does_not_keep_base_fragment
    assert_equal("http://a/b", join("http://a/b#f", ""))
    assert_equal("http://a/b?x", join("http://a/b#f", "?x"))
    assert_equal("http://a/c", join("http://a/b#f", "c"))
  end

  def test_join_keeps_base_query_only_without_path_or_query
    assert_equal("http://a/b?q", join("http://a/b?q", ""))
    assert_equal("http://a/b?q#f", join("http://a/b?q", "#f"))
    assert_equal("http://a/b?", join("http://a/b?q", "?"))
    assert_equal("http://a/c", join("http://a/b?q", "c"))
    assert_equal("http://a/c", join("http://a/b?q", "/c"))
  end

  def test_join_empty_query_and_fragment
    assert_equal("http://a/b/c/d;p?", join(RFC3986_BASE, "?"))
    assert_equal("http://a/b/c/d;p?q#", join(RFC3986_BASE, "#"))
  end

  def test_join_preprocesses_relative_reference
    assert_equal("http://a/b/c/g", join(RFC3986_BASE, " \tg\n "))
  end

  def test_join_percent_encodes_relative_reference
    assert_equal("http://a/b/c/a%20b?c%20d#e%20f", join(RFC3986_BASE, "a b?c d#e f"))
    assert_equal("http://a/b/c/d;p?%27", join(RFC3986_BASE, "?'"))
  end

  def test_join_non_special_base
    base = "foo://h/a/b"
    assert_equal("foo://h/a/c", join(base, "c"))
    assert_equal("foo://x/y", join(base, "//x/y"))
    assert_equal("foo://h/c", join(base, "/c"))
    assert_equal("foo://h/a/", join(base, "."))
    assert_equal("foo://h/", join(base, "../.."))
  end

  def test_join_non_special_base_does_not_treat_backslash_as_slash
    assert_equal("foo://h/\\x", join("foo://h/a/b", "/\\x"))
    assert_equal("foo://h/a/\\x", join("foo://h/a/b", "\\x"))
  end

  def test_join_non_special_base_with_empty_host
    assert_equal("foo:///a/c", join("foo:///a/b", "c"))
    assert_equal("foo://", join("foo://", ""))
  end

  def test_join_hostless_base
    assert_equal("foo:/a/c", join("foo:/a/b", "c"))
    assert_equal("foo:/.//c", join("foo:/a/b", "..//c"))
    assert_equal("foo:/c", join("foo:/a/b", "/c"))
  end

  def test_join_base_with_opaque_path_accepts_only_fragment
    assert_equal("foo:bar#f", join("foo:bar", "#f"))
    assert_equal("foo:bar?q#f", join("foo:bar?q", "#f"))
    assert_equal("foo:bar#", join("foo:bar#x", "#"))
  end

  def test_join_base_with_opaque_path_rejects_anything_else
    ["", "x", "?q", "/x", "//x"].each do |rel|
      assert_raise(URI::InvalidURIError, rel) { join("foo:bar", rel) }
    end
  end

  def test_join_with_multiple_references
    assert_equal("http://a/b/d/e", join("http://a/b/c", "d/", "e"))
    assert_equal("http://x/z", join("http://a/b", "http://x/y", "z"))
  end

  def test_join_with_uri_objects
    base = URI::WHATWG_PARSER.parse("http://a/b/c")
    assert_equal("http://a/b/d", join(base, "d"))
    assert_equal("http://x/", join("http://a/", URI::WHATWG_PARSER.parse("http://x/")))
  end

  def test_join_result_is_bound_to_whatwg_parser
    assert_same(URI::WHATWG_PARSER, URI::WHATWG_PARSER.join("http://a/b", "c").parser)
  end

  def test_join_fails_without_absolute_base
    assert_raise(URI::BadURIError) { join("g", "h") }
    assert_raise(URI::BadURIError) { join(URI::RFC3986_PARSER.parse("g"), "h") }
  end

  def test_join_rejects_non_string_reference
    assert_raise(ArgumentError) { join("http://a/", nil) }
    assert_raise(ArgumentError) { join("http://a/", 1) }
  end

  def test_uri_join_uses_whatwg_parser_after_switch
    URI.parser = URI::WHATWG_PARSER
    assert_equal("http://a/b/c/g", URI.join(RFC3986_BASE, "http:g").to_s)
  end

  def test_merge_resolves_with_whatwg_rules
    uri = URI::WHATWG_PARSER.parse("http://a/b/c")
    {
      "d" => "http://a/b/d",
      "../x" => "http://a/x",
      "//h/p" => "http://h/p",
      "?y" => "http://a/b/c?y",
      "#f" => "http://a/b/c#f",
      "http:g" => "http://a/b/g",
      "\\g" => "http://a/g",
      "http://q/" => "http://q/",
    }.each do |rel, expected|
      assert_equal(expected, uri.merge(rel).to_s, rel)
      assert_equal(expected, (uri + rel).to_s, rel)
    end
  end

  def test_merge_result_is_bound_to_whatwg_parser
    uri = URI::WHATWG_PARSER.parse("http://a/b/c") + "d"
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal("http://a/b/e", (uri + "e").to_s)
  end

  def test_merge_with_uri_object
    uri = URI::WHATWG_PARSER.parse("http://a/b/c")
    assert_equal("http://a/b/d", uri.merge(URI::RFC3986_PARSER.parse("d")).to_s)
  end

  def test_merge_bang
    uri = URI::WHATWG_PARSER.parse("http://a/b/c")
    assert_same(uri, uri.merge!("d"))
    assert_equal("http://a/b/d", uri.to_s)
    assert_nil(uri.merge!(""))
  end

  def rfc3986_components(uri)
    %i[scheme userinfo host port path query fragment opaque].map { |c| uri.__send__(c) }
  end

  # A URL that a URI of RFC3986_PARSER cannot take has a component that
  # fails its check, after the components set before it.
  def test_merge_bang_of_an_rfc3986_uri_that_fails_leaves_it_unchanged
    ["http://h2/a|b", "http://h2:8080/%zz", "http://h2/a|b?q#f", "http://h2/a%7C/|"].each do |str|
      uri = URI::RFC3986_PARSER.parse("http://h:8000/a?q#f")
      before = [uri.to_s, *rfc3986_components(uri)]
      assert_raise(URI::InvalidComponentError, str) { uri.merge!(URI(str)) }
      assert_equal(before, [uri.to_s, *rfc3986_components(uri)], str)
      assert_same(URI::RFC3986_PARSER, uri.parser, str)
    end
  end

  def test_merge_bang_of_a_frozen_rfc3986_uri_leaves_it_unchanged
    uri = URI::RFC3986_PARSER.parse("http://h/a").freeze
    assert_raise(FrozenError) { uri.merge!("b") }
    assert_raise(FrozenError) { uri.merge!(URI("http://h2/a|b")) }
    assert_equal("http://h/a", uri.to_s)
  end

  def test_merge_bang_of_an_rfc3986_uri_that_succeeds
    [["b", "http://h:8000/b"], ["?r", "http://h:8000/a?r"], ["#g", "http://h:8000/a?q#g"],
     [URI("http://h2/a?b|c"), "http://h2/a?b|c"], [URI("http://h2:8080/x"), "http://h2:8080/x"]].each do |ref, str|
      uri = URI::RFC3986_PARSER.parse("http://h:8000/a?q#f")
      assert_same(uri, uri.merge!(ref), str)
      assert_equal(str, uri.to_s, str)
      assert_instance_of(URI::HTTP, uri, str)
    end
    uri = URI::RFC3986_PARSER.parse("http://h/a")
    assert_nil(uri.merge!(URI::RFC3986_PARSER.parse("http://h/a")))
    assert_raise(ArgumentError) { uri.merge!(URI("https://h/a|b")) }
    assert_equal("http://h/a", uri.to_s)
  end

  def test_merge_does_not_modify_receiver
    uri = URI::WHATWG_PARSER.parse("http://a/b/c?q#f")
    assert_equal("http://a/b/d", uri.merge("d").to_s)
    assert_equal("http://a/b/c?q#f", uri.to_s)
  end

  def test_merge_rejects_non_string
    assert_raise(ArgumentError) { URI::WHATWG_PARSER.parse("http://a/") + 1 }
  end

  def test_merge_after_parser_switch
    URI.parser = URI::WHATWG_PARSER
    assert_equal("http://a/b/g", (URI("http://a/b/c") + "http:g").to_s)
  end

  def test_rfc3986_merge_is_unchanged
    assert_equal("http:g", (URI::RFC3986_PARSER.parse("http://a/b/c") + "http:g").to_s)
  end

  def test_split_without_base_of_relative_reference
    assert_equal([nil, nil, nil, nil, nil, "g", nil, nil, nil], split("g"))
  end

  # --- file ---------------------------------------------------------
  # https://url.spec.whatwg.org/#file-state
  # https://url.spec.whatwg.org/#file-slash-state
  # https://url.spec.whatwg.org/#file-host-state
  # https://url.spec.whatwg.org/#windows-drive-letter
  # https://url.spec.whatwg.org/#shorten-a-urls-path

  def file(input, base = nil)
    base ? join(base, input) : URI::WHATWG_PARSER.parse(input).to_s
  end

  def test_file_with_empty_host
    assert_equal("file:///tmp/a", file("file:///tmp/a"))
    assert_equal(["", "/tmp/a"], split("file:///tmp/a").values_at(HOST, PATH))
  end

  def test_file_with_host
    assert_equal(["host", "/a"], split("file://host/a").values_at(HOST, PATH))
    assert_equal("file://host/a", file("FILE://HOST/a"))
  end

  def test_file_without_slashes_has_empty_host
    assert_equal(["", "/a"], split("file:a").values_at(HOST, PATH))
    assert_equal(["", "/a"], split("file:/a").values_at(HOST, PATH))
    assert_equal(["", "/"], split("file:").values_at(HOST, PATH))
  end

  def test_file_backslashes_are_slashes
    assert_equal("file://host/a/b", file("file:\\\\host\\a\\b"))
    assert_equal("file:///a", file("file:\\a"))
  end

  def test_file_more_than_two_slashes_keep_empty_host
    assert_equal("file:////a", file("file:////a"))
    assert_equal("file:///localhost//cat", file("file:///localhost//cat"))
    assert_equal("file:////localhost//cat", file("file://\\/localhost//cat"))
  end

  def test_file_localhost_is_empty_host
    assert_equal("file:///a", file("file://localhost/a"))
    assert_equal("file:///a", file("file://LOCALHOST/a"))
    assert_equal("file:///", file("file://localhost"))
    assert_equal("file://localhost.example/a", file("file://localhost.example/a"))
  end

  def test_file_host_is_a_domain
    assert_equal("file://example.com/", file("file://EX%41MPLE.com/"))
    assert_equal("file://127.0.0.1/", file("file://0x7f.1/"))
    assert_equal("file://[::1]/", file("file://[0::1]/"))
  end

  def test_file_host_has_no_port_or_userinfo
    ["file://example:1/", "file://example:/", "file://u@host/", "file://u:p@host/", "file://ho st/"].each do |input|
      assert_raise(URI::InvalidURIError, input) { split(input) }
    end
  end

  def test_file_query_and_fragment
    assert_equal("file:///a?q#f", file("file:///a?q#f"))
    assert_equal("file://host/?q", file("file://host?q"))
  end

  def test_file_drive_letter_is_normalized_in_first_segment
    assert_equal("file:///C:/m/", file("file:C|/m/"))
    assert_equal("file:///c:/foo/bar.html", file("file:c:\\foo\\bar.html"))
    assert_equal("file:///C:/", file("file:///C|/"))
    assert_equal("file:///C:", file("file:///C|"))
  end

  def test_file_drive_letter_only_in_first_segment
    assert_equal("file:///a/C|/", file("file:///a/C|/"))
  end

  def test_file_not_a_drive_letter
    assert_equal("file:///C||/m/", file("file:C||/m/"))
    assert_equal("file:///1:/", file("file:///1:/"))
    assert_equal("file:///C%3A/", file("file:///C%3A/"))
    assert_equal("file:///C%7C/", file("file:///C%7C/"))
    assert_equal("file:///CC:/", file("file:///CC:/"))
  end

  def test_file_drive_letter_in_host_position_is_a_path
    assert_equal("file:///C:/", file("file://C:/"))
    assert_equal("file:///C:/", file("file://C|/"))
    assert_equal("file:///d:", file("//d:", "file:///C:/a/b"))
  end

  def test_file_double_dot_does_not_remove_drive_letter
    assert_equal("file:///C:/", file("file:///C:/.."))
    assert_equal("file:///C:/", file("file:///C:/a/../.."))
    assert_equal("file:///C:/", file("..", "file:///C:/"))
    assert_equal("file:///d:/", file("//d:/..", "file:///C:/a/b"))
  end

  def test_file_double_dot_removes_other_first_segments
    assert_equal("file:///", file("file:///a/.."))
    assert_equal("file:///", file("file:///C|a/.."))
  end

  def test_file_drive_letter_with_host_keeps_host
    assert_equal("file://host/C:/", file("file://host/C|/"))
    assert_equal("file://host/C:", file("C|", "file://host/dir/file"))
  end

  def test_file_relative_to_file_base
    base = "file:///tmp/mock/path"
    assert_equal("file:///tmp/mock/a", file("a", base))
    assert_equal("file:///tmp/mock/a", file("file:a", base))
    assert_equal("file:///a", file("/a", base))
    assert_equal("file:///a", file("file:/a", base))
    assert_equal("file://h/a", file("//h/a", base))
    assert_equal("file:///", file("//", base))
    assert_equal("file:///", file("///", base))
    assert_equal("file:///test", file("///test", base))
  end

  def test_file_relative_keeps_base_host
    base = "file://host/dir/file"
    assert_equal("file://host/dir/a", file("a", base))
    assert_equal("file://host/a", file("/a", base))
    assert_equal("file://host/dir/C|a", file("C|a", base))
  end

  def test_file_relative_keeps_base_query_only_when_empty
    base = "file:///test?test#test"
    assert_equal("file:///test?test", file("file:", base))
    assert_equal("file:///test?x", file("file:?x", base))
    assert_equal("file:///test?test#x", file("file:#x", base))
    assert_equal("file:///a", file("a", base))
  end

  def test_file_relative_drive_letter_replaces_base_path
    base = "file:///tmp/mock/path"
    assert_equal("file:///C:/foo/bar", file("C|/foo/bar", base))
    assert_equal("file:///C:/foo/bar", file("/C|\\foo\\bar", base))
    assert_equal("file:///C:/foo/bar", file("//C|/foo/bar", base))
    assert_equal("file://host/C:", file("C|", "file://host/D:/dir1/dir2/file"))
  end

  def test_file_absolute_path_keeps_base_drive_letter
    assert_equal("file:///C:/", file("/", "file:///C:/a/b"))
    assert_equal("file://h/C:/", file("/", "file://h/C:/a/b"))
    assert_equal("file:///C:/x", file("/x", "file:///C:/a/b"))
  end

  def test_file_absolute_path_with_own_drive_letter
    assert_equal("file:///c:/foo/bar", file("/c|/foo/bar", "file:///c:/baz/qux"))
  end

  def test_file_relative_to_non_file_base_is_not_file
    assert_equal("http://a/C|/x", file("C|/x", "http://a/b"))
  end

  def test_file_scheme_from_non_file_base
    assert_equal("file:///a", file("file:/a", "http://a/b"))
    assert_equal("file:///C:/", file("file:C|/", "http://a/b"))
  end

  def test_file_dot_prefix_is_never_needed
    # A file URL always has a host (possibly empty), so a path starting
    # with "//" needs no "/." prefix.
    assert_equal("file:////p", file("file:.//p"))
    assert_equal("file:////p", file("file:/.//p"))
  end

  # --- building URI objects -----------------------------------------
  # URI::Generic#query= re-escapes the query by RFC 3986 rules; the URL
  # Standard's query must reach the URI object unchanged.

  def test_parse_keeps_query_characters_rfc3986_would_escape
    assert_equal("'", URI::WHATWG_PARSER.parse("foo://h/?'").query)
    assert_equal("`{}", URI::WHATWG_PARSER.parse("http://h/?`{}").query)
    assert_equal("http://h/?`{}|^", URI::WHATWG_PARSER.parse("http://h/?`{}|^").to_s)
  end

  def test_parse_keeps_stray_percent_sign_in_query
    assert_equal("%GH", URI::WHATWG_PARSER.parse("http://h/?%GH").query)
    assert_equal("a%", URI::WHATWG_PARSER.parse("http://h/?a%").query)
    assert_equal("http://h/?%zz", URI::WHATWG_PARSER.parse("http://h/?%zz").to_s)
  end

  def test_join_keeps_query_unchanged
    assert_equal("%GH'", URI::WHATWG_PARSER.join("foo://h/", "?%GH'").query)
  end

  def test_parse_without_query_has_nil_query
    assert_nil(URI::WHATWG_PARSER.parse("http://h/").query)
    assert_equal("", URI::WHATWG_PARSER.parse("http://h/?").query)
  end

  # Scheme-specific classes are used only where their rules agree with
  # the URL Standard. URI::MailTo validates the opaque part, and
  # URI::LDAP drops its default port, so those schemes get URI::Generic.
  # URI::FTP follows the URL Standard, and keeps its API of RFC 1738.

  def test_parse_uses_scheme_classes_for_http_https_ws_wss_ftp_and_file
    {
      "http://h/" => URI::HTTP,
      "https://h/" => URI::HTTPS,
      "ws://h/" => URI::WS,
      "wss://h/" => URI::WSS,
      "ftp://h/" => URI::FTP,
      "FTP://h/" => URI::FTP,
      "file:///a" => URI::File,
    }.each do |input, klass|
      assert_instance_of(klass, URI::WHATWG_PARSER.parse(input), input)
    end
  end

  def test_parse_uses_generic_for_other_schemes
    %w[mailto:a@example.com ldap://h/ ldaps://h/ foo:bar ftps://h/].each do |input|
      assert_instance_of(URI::Generic, URI::WHATWG_PARSER.parse(input), input)
    end
  end

  # --- URI::FTP ------------------------------------------------------

  def test_parse_ftp_is_a_url
    uri = URI("FTP://H:21/a/./b/../c")
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal("ftp://h/a/c", uri.to_s)
    assert_equal(URI("ftp://h/a/c"), uri)
    assert_equal("ftp://xn--wgv71a.jp/", URI("ftp://\u{65E5}\u{672C}.jp").to_s)
    assert_equal("ftp://127.0.0.1/", URI("ftp://0x7f.1/").to_s)
  end

  def test_parse_ftp_default_port_is_omitted
    assert_equal(["ftp://h/", 21], [URI("ftp://h:21/").to_s, URI("ftp://h:21/").port])
    assert_equal(["ftp://h:80/", 80], [URI("ftp://h:80/").to_s, URI("ftp://h:80/").port])
  end

  def test_parse_ftp_typecode
    {
      "ftp://h/a/b;type=i" => ["a/b", "i"],
      "ftp://h/a;type=a" => ["a", "a"],
      "ftp://h/;type=d" => ["", "d"],
      "ftp://h/a;type=i;type=a" => ["a;type=i", "a"],
      "ftp://h/a;type=i?q#f" => ["a", "i"],
      # Only a lowercase ";type=" with a, i or d is a typecode.
      "ftp://h/a;type=x" => ["a;type=x", nil],
      "ftp://h/a;type=" => ["a;type=", nil],
      "ftp://h/a;type=ii" => ["a;type=ii", nil],
      "ftp://h/a;TYPE=i" => ["a;TYPE=i", nil],
      "ftp://h/a;type=I" => ["a;type=I", nil],
      "ftp://h/a;type=i/b" => ["a;type=i/b", nil],
      "ftp://h/a" => ["a", nil],
      "ftp://h" => ["", nil],
    }.each do |input, (path, typecode)|
      uri = URI(input)
      assert_equal([path, typecode], [uri.path, uri.typecode], input)
      # The serialization is the URL Standard's, the typecode included.
      assert_equal(URI::WHATWG_PARSER.split(input).values_at(5, 7, 8), URI::WHATWG_PARSER.split(uri.to_s).values_at(5, 7, 8), input)
    end
    assert_equal("ftp://h/a;type=i?q#f", URI("ftp://h/a;type=i?q#f").to_s)
  end

  def test_parse_ftp_path_is_of_rfc1738
    # A path starts at the login directory, and "%2F" at its start is
    # the root directory, as open-uri reads it.
    assert_equal("/etc/x", URI("ftp://h/%2Fetc/x").path)
    assert_equal("/etc", URI("ftp://h/%2Fetc;type=a").path)
    assert_equal("%2f", URI("ftp://h/%2f").path)
    assert_equal("/a", URI("ftp://h//a").path)
    assert_equal("ftp://h//a", URI("ftp://h//a").to_s)
  end

  def test_parse_ftp_as_open_uri_reads_it
    uri = URI("ftp://u:p@h:2121/%2Fdir/file.txt;type=a")
    assert_equal(["h", 2121, "u:p", "/dir/file.txt", "a"],
                 [uri.hostname, uri.port, uri.userinfo, uri.path, uri.typecode])
  end

  def test_ftp_setters_keep_the_typecode
    uri = URI("ftp://h/a/b;type=i")
    uri.host = "G"
    assert_equal(["ftp://g/a/b;type=i", "i"], [uri.to_s, uri.typecode])
    uri.port = 2121
    uri.user = "u"
    assert_equal("ftp://u@g:2121/a/b;type=i", uri.to_s)
    uri.query = "q"
    assert_equal("ftp://u@g:2121/a/b;type=i?q", uri.to_s)
  end

  def test_ftp_path_setter_takes_a_path_of_rfc1738
    uri = URI("ftp://h/a;type=i")
    uri.path = "c/./d"
    assert_equal(["ftp://h/c/d;type=i", "c/d", "i"], [uri.to_s, uri.path, uri.typecode])
    uri.path = "/etc"
    assert_equal(["ftp://h/%2Fetc;type=i", "/etc"], [uri.to_s, uri.path])
    uri.path = ""
    assert_equal(["ftp://h/;type=i", ""], [uri.to_s, uri.path])
  end

  def test_ftp_typecode_setter
    uri = URI("ftp://h/a")
    uri.typecode = "d"
    assert_equal(["ftp://h/a;type=d", "d"], [uri.to_s, uri.typecode])
    assert_equal(URI("ftp://h/a;type=d"), uri)
    %w[x I ii].each do |typecode|
      assert_raise(URI::InvalidComponentError, typecode) { uri.typecode = typecode }
    end
    assert_equal("ftp://h/a;type=d", uri.to_s)
  end

  def test_ftp_merge_and_route_follow_the_url_standard
    base = URI("ftp://h/a/b;type=i")
    uri = base + "c"
    assert_equal(["ftp://h/a/c", nil], [uri.to_s, uri.typecode])
    uri = base + "c;type=a"
    assert_equal(["ftp://h/a/c;type=a", "a"], [uri.to_s, uri.typecode])
    assert_equal("ftp://h/c", (base + "../c").to_s)
    assert_equal("ftp://h/a/b;type=i?q", (base + "?q").to_s)
    assert_equal("ftp://h/a/b;type=i?q", URI.join("ftp://h/a/b;type=i", "?q").to_s)
    assert_instance_of(URI::FTP, base + "c")
    route = URI("ftp://h/a/b").route_to("ftp://h/a/c;type=i")
    assert_equal("c;type=i", route.to_s)
    assert_equal("ftp://h/a/c;type=i", (URI("ftp://h/a/b") + route).to_s)
  end

  def test_ftp_merge_bang
    uri = URI("ftp://h/a/b;type=i")
    uri.merge!("c")
    assert_equal(["ftp://h/a/c", nil], [uri.to_s, uri.typecode])
    uri = URI("ftp://h/a/b;type=i")
    uri.merge!("c;type=a")
    assert_equal(["ftp://h/a/c;type=a", "a"], [uri.to_s, uri.typecode])
    uri = URI("ftp://h/a/b;type=i")
    uri.merge!("?q")
    assert_equal(["ftp://h/a/b;type=i?q", "i"], [uri.to_s, uri.typecode])
  end

  # #scheme= keeps URI::FTP, while #merge returns a URI of the class of
  # the new scheme, which has no typecode.
  def test_ftp_merge_bang_after_the_scheme_changes
    uri = URI("ftp://h/a/b;type=i")
    uri.scheme = "http"
    uri.merge!("c")
    assert_equal([URI::FTP, "http://h/a/c", nil, 80], [uri.class, uri.to_s, uri.typecode, uri.port])

    uri = URI("ftp://h/a/b;type=i")
    uri.scheme = "https"
    uri.merge!("c;type=a")
    assert_equal(["https://h/a/c;type=a", "a", 443], [uri.to_s, uri.typecode, uri.port])

    uri = URI("ftp://h/a/b;type=i")
    uri.scheme = "ws"
    uri.merge!("?q")
    assert_equal(["ws://h/a/b;type=i?q", "i"], [uri.to_s, uri.typecode])
  end

  # A URL of another class and scheme is rejected, and the URI keeps its
  # typecode. A URL of the same class is taken, as Generic#merge! does.
  def test_ftp_merge_bang_with_a_url_of_another_scheme
    uri = URI("ftp://h/a/b;type=i")
    assert_raise(ArgumentError) { uri.merge!("http://g/c") }
    assert_equal(["ftp://h/a/b;type=i", "i"], [uri.to_s, uri.typecode])

    uri = URI("ftp://h/a/b;type=i")
    uri.scheme = "http"
    assert_raise(ArgumentError) { uri.merge!("https://g/c") }
    assert_equal(["http://h/a/b;type=i", "i"], [uri.to_s, uri.typecode])

    uri = URI("ftp://h/a/b;type=i")
    uri.scheme = "http"
    uri.merge!("ftp://g/c;type=a")
    assert_equal(["ftp://g/c;type=a", "a"], [uri.to_s, uri.typecode])
  end

  def test_http_merge_bang_after_the_scheme_changes_to_ftp
    uri = URI("http://h/a/b")
    uri.scheme = "ftp"
    uri.merge!("c;type=i")
    assert_equal([URI::HTTP, "ftp://h/a/c;type=i", 21], [uri.class, uri.to_s, uri.port])
  end

  # to_s, which == and hash of a URL use, does not change a frozen URI.
  def test_frozen_ftp
    ["ftp://h/a;type=i", "ftp://h/a;type=a", "ftp://h/a;type=d", "ftp://h/a", "ftp://h/", "ftp://u:p@h:2121/%2Fa;type=i"].each do |str|
      uri = URI::WHATWG_PARSER.parse(str).freeze
      other = URI::WHATWG_PARSER.parse(str)
      assert_equal(other.to_s, uri.to_s, str)
      assert_equal(other.inspect.sub(/0x\h+/, ""), uri.inspect.sub(/0x\h+/, ""), str)
      assert_equal(other, uri, str)
      assert_equal(uri, other, str)
      assert_operator(uri, :eql?, other, str)
      assert_equal(other.hash, uri.hash, str)
      assert_equal((other + "b").to_s, (uri + "b").to_s, str)
      assert_equal(other.route_to("ftp://h/b").to_s, uri.route_to("ftp://h/b").to_s, str)
      assert_equal([other.path, other.typecode], [uri.path, uri.typecode], str)
      assert_predicate(uri, :frozen?)
    end
  end

  def test_frozen_rfc3986_ftp
    uri = URI::RFC3986_PARSER.parse("ftp://h/a;type=i").freeze
    assert_equal("ftp://h/a;type=i", uri.to_s)
    assert_equal(URI::RFC3986_PARSER.parse("ftp://h/a;type=i"), uri)
  end

  def test_ftp_to_s_keeps_the_path
    uri = URI::WHATWG_PARSER.parse("ftp://h/a;type=i")
    uri.to_s
    assert_equal(["a", "i", "ftp://h/a;type=i"], [uri.path, uri.typecode, uri.to_s])
  end

  FTP_STRINGS = [
    "ftp://h/a;type=i", "ftp://h/a;type=a", "ftp://h/a;type=d", "ftp://h/a", "ftp://h/",
    "ftp://h/a;type=i?q", "ftp://h/a;type=i#f", "ftp://h/a;type=i?q#f", "ftp://h/a;type=i?#",
    "ftp://h/;type=i", "ftp://u:p@h:2121/%2Fa;type=i", "ftp://h/a;type=x", "ftp://h/a;type=i;type=a",
  ]

  # #to_s does not set the path even for a while, so it writes a frozen
  # URI as it is. Generic#to_s reads #userinfo after the path, so the path
  # it sees there is the one #to_s writes. (The serializer of a URL reads
  # no method.)
  def assert_to_s_leaves_the_path(uri, message)
    paths = []
    uri.define_singleton_method(:userinfo) { paths << @path; super() }
    path = uri.instance_variable_get(:@path)
    str = uri.to_s
    assert_same(path, uri.instance_variable_get(:@path), message)
    if uri.__send__(:whatwg_url?)
      assert_empty(paths, message)
    else
      assert_equal([path], paths.uniq, message)
    end
    assert_equal(str, uri.dup.freeze.to_s, message)
    str
  end

  # FTP#to_s changed the path of the URI for a while, so another thread
  # comparing it, as #== and #hash of a URL call #to_s, could see the
  # typecode twice in the path and keep it there.
  def test_ftp_to_s_does_not_change_the_path
    FTP_STRINGS.each do |str|
      assert_equal(str, assert_to_s_leaves_the_path(URI::WHATWG_PARSER.parse(str), str), str)
      assert_equal(str, assert_to_s_leaves_the_path(URI::RFC3986_PARSER.parse(str), "RFC3986 #{str}"), str)
    end
    uri = URI::FTP.build(host: "h", path: "a", typecode: "i")
    assert_equal("ftp://h/a;type=i", assert_to_s_leaves_the_path(uri, "build"))
  end

  def test_ftp_compared_in_threads_keeps_the_path
    uri = URI::WHATWG_PARSER.parse("ftp://h/a;type=i")
    other = URI::WHATWG_PARSER.parse("ftp://h/a;type=i")
    4.times.map { Thread.new { 200.times { uri == other; uri.hash; uri.to_s; Thread.pass } } }.each(&:join)
    assert_equal(["a", "i", "ftp://h/a;type=i"], [uri.path, uri.typecode, uri.to_s])
  end

  # Generic#to_str was an alias of Generic#to_s, which a subclass
  # overriding #to_s does not change, so it left out the typecode.
  def test_to_str_is_to_s
    uris = FTP_STRINGS.flat_map do |str|
      [URI::WHATWG_PARSER.parse(str), URI::RFC3986_PARSER.parse(str)]
    end
    uris += [URI::FTP.build(host: "h", path: "a", typecode: "i"), URI::WHATWG_PARSER.parse("ftp://h/a;type=i").freeze,
             URI("http://h/a?q#f"), URI("file:///a"), URI("mailto:a@b"), URI("a/b"), URI("")]
    uris.each do |uri|
      assert_equal(uri.to_s, uri.to_str, uri.to_s)
      assert_equal("<#{uri}>", "<" + uri + ">", uri.to_s)
    end
  end

  # Each file of a scheme class can be required alone, as uri/file
  # requires uri/generic only.
  def test_build_and_parse_with_a_scheme_class_required_alone
    [["uri/generic", "Generic", "foo://h/a"], ["uri/file", "File", "file:///a"], ["uri/http", "HTTP", "http://h/a"],
     ["uri/https", "HTTPS", "https://h/a"], ["uri/ws", "WS", "ws://h/a"], ["uri/wss", "WSS", "wss://h/a"],
     ["uri/ftp", "FTP", "ftp://h/a"]].each do |feature, name, str|
      assert_separately([], <<~RUBY)
        require #{feature.dump}
        klass = URI::#{name}
        uri = klass.new(*URI::WHATWG_PARSER.split(#{str.dump}), nil, nil)
        assert_equal([#{str.dump}, true], [uri.to_s, uri.__send__(:whatwg_url?)], "new")
        components = klass.component.drop(1).map { |c| [c, uri.__send__(c)] }.to_h.compact
        assert_equal(#{str.dump}, klass.build(components).to_s, "build") unless klass == URI::Generic
        assert_equal(#{str.dump}, URI(#{str.dump}).to_s, "parse")
        assert_equal(#{str.dump}, URI.join(#{str.dump}, "a").to_s, "join")
      RUBY
    end
  end

  # A URI of RFC3986_PARSER does not keep the parser, as #parser gives
  # it for a URI that is not a URL, so Marshal does not copy it.
  def test_marshal_of_rfc3986_uris
    [URI("/a"), URI("a?q#f"), URI(""), URI("//h/a"), URI::RFC3986_PARSER.parse("http://h/a"),
     URI::RFC3986_PARSER.parse("mailto:a@b"), URI::RFC3986_PARSER.parse("ftp://h/a;type=i"),
     URI::Generic.new(nil, nil, nil, nil, nil, "/a", nil, nil, nil, URI::RFC3986_PARSER),
     URI::RFC3986_PARSER.parse("http://h/") + "a"].each do |uri|
      dump = Marshal.dump(uri)
      loaded = Marshal.load(dump)
      assert_not_include(dump, "Parser", uri.to_s)
      assert_equal(uri, loaded, uri.to_s)
      assert_operator(uri, :eql?, loaded, uri.to_s)
      assert_equal(uri.hash, loaded.hash, uri.to_s)
      assert_same(URI::RFC3986_PARSER, loaded.parser, uri.to_s)
      assert_same(URI::RFC3986_PARSER, uri.parser, uri.to_s)
    end
  end

  def test_marshal_of_urls
    ["http://h/a?q#f", "file:///a", "foo://h/a", "mailto:a@b", "http://u:p@h:8080/"].each do |str|
      uri = URI(str)
      dump = Marshal.dump(uri)
      loaded = Marshal.load(dump)
      assert_not_include(dump, "Parser", str)
      assert_equal(uri, loaded, str)
      assert_operator(uri, :eql?, loaded, str)
      assert_equal(uri.hash, loaded.hash, str)
      assert_same(URI::WHATWG_PARSER, loaded.parser, str)
    end
  end

  # A version of uri that has RFC3986_PARSER as the default parser calls
  # @parser as a parser unless it is nil or false, so a URL of
  # DEFAULT_PARSER keeps false in it, and is a URI of RFC3986_PARSER when
  # the version loads it with Marshal.
  def test_url_of_default_parser_keeps_false_in_its_parser
    set_scheme = ->(s, scheme) { URI(s).tap { |u| u.scheme = scheme } }
    merged_built = URI::HTTP.build(host: "a", path: "/b")
    URI("http://x/") + merged_built
    frozen = URI("http://a/b").freeze
    {
      "parsed" => URI("http://u:p@a:8080/b?q#f"),
      "parsed foo" => URI("foo:bar"),
      "parsed ftp" => URI("ftp://a/b;type=i"),
      "parsed file" => URI("file:///a"),
      "parsed mailto" => URI("mailto:a@b"),
      "joined" => URI.join("http://a/", "b"),
      "merged" => URI("http://a/") + "b",
      "HTTP.build" => URI::HTTP.build(host: "a", path: "/b"),
      "HTTP.build merged" => merged_built,
      "Generic.new http" => URI::Generic.new("http", nil, "a", nil, nil, "/", nil, nil, nil),
      "HTTP.new https" => URI::HTTP.new("https", nil, "a", nil, nil, "/", nil, nil, nil),
      "http to https" => set_scheme.("http://a/", "https"),
      "host set" => URI("http://a/").tap { |u| u.host = "b" },
      "frozen" => frozen,
      "frozen merged" => frozen.tap { |u| URI("http://x/") + u },
    }.each do |label, uri|
      [uri, uri.dup, uri.clone, Marshal.load(Marshal.dump(uri))].each do |u|
        assert_false(u.instance_variable_get(:@parser), label)
        assert_same(URI::WHATWG_PARSER, u.parser, label)
      end
    end
  end

  # A parser of another instance is kept, as before.
  def test_marshal_keeps_another_parser
    parser = URI::RFC3986_Parser.new
    uri = URI::Generic.new(nil, nil, nil, nil, nil, "/a", nil, nil, nil, parser)
    assert_same(parser, uri.parser)
    assert_instance_of(URI::RFC3986_Parser, Marshal.load(Marshal.dump(uri)).parser)
  end

  def test_ftp_marshal_keeps_the_typecode
    uri = Marshal.load(Marshal.dump(URI("ftp://h/a;type=i")))
    assert_equal(["ftp://h/a;type=i", "i", URI::WHATWG_PARSER], [uri.to_s, uri.typecode, uri.parser])
  end

  # As the other components of a URL, the path of RFC 1738 and the
  # typecode of an ftp URL are frozen, so that it changes only through
  # its setters.
  def assert_frozen_ftp(uri, message = uri.to_s)
    %i[user password host path typecode query fragment].each do |component|
      value = uri.public_send(component)
      next if value.nil?
      assert_predicate(value, :frozen?, "#{message}: #{component}")
    end
  end

  def test_components_of_an_ftp_url_are_frozen
    ["ftp://u:p@h/a/b;type=i?q#f", "ftp://h/a", "ftp://h", "ftp://h/%2Fa;type=d", "ftp://h/a;type=x"].each do |str|
      assert_frozen_ftp(URI(str), str)
    end
    uri = URI("ftp://h/a/b;type=i")
    assert_raise(FrozenError) { uri.path << "x" }
    assert_raise(FrozenError) { uri.typecode << "x" }
    assert_equal("ftp://h/a/b;type=i", uri.to_s)
  end

  def test_components_of_an_ftp_url_after_a_setter_are_frozen
    uri = URI("ftp://h/a;type=i")
    typecode = "d".dup
    uri.typecode = typecode
    assert_frozen_ftp(uri, "typecode =")
    assert_not_predicate(typecode, :frozen?)
    path = "c".dup
    uri.path = path
    assert_frozen_ftp(uri, "path =")
    assert_not_predicate(path, :frozen?)
    assert_equal("ftp://h/c;type=d", uri.to_s)
  end

  def test_components_of_a_merged_or_loaded_ftp_url_are_frozen
    base = URI("ftp://h/a/b;type=i")
    assert_frozen_ftp(base + "c;type=a", "merge")
    assert_frozen_ftp(URI.join("ftp://h/a", "b;type=d"), "join")
    uri = URI("ftp://h/a")
    uri.merge!("c;type=d")
    assert_frozen_ftp(uri, "merge!")
    assert_frozen_ftp(Marshal.load(Marshal.dump(base)), "Marshal")
    assert_frozen_ftp(Marshal.load(Marshal.dump(base)).freeze, "Marshal frozen")
    assert_frozen_ftp(URI::FTP.build(host: "h", path: "/a", typecode: "i"), "build")
  end

  def test_components_of_an_rfc3986_ftp_uri_are_not_frozen
    uri = URI::RFC3986_PARSER.parse("ftp://h/a;type=i")
    assert_not_predicate(uri.path, :frozen?)
    assert_not_predicate(uri.typecode, :frozen?)
  end

  def test_build_ftp_is_a_url
    uri = URI::FTP.build(host: "H", path: "a/./b", typecode: "i")
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal(["ftp://h/a/b;type=i", "a/b", "i"], [uri.to_s, uri.path, uri.typecode])
    assert_equal("ftp://h/%2Fetc", URI::FTP.build(host: "h", path: "/etc").to_s)
    assert_equal("ftp://h/", URI::FTP.build(host: "h", path: "").to_s)
    assert_equal("ftp://xn--wgv71a.jp/a", URI::FTP.build(host: "\u{65E5}\u{672C}.jp", path: "a").to_s)
    assert_equal("ftp://u:p@h:2121/a;type=a", URI::FTP.build(["u:p", "h", 2121, "a", "a"]).to_s)
    assert_equal("ftp://h/a", URI::Generic.new("ftp", nil, "h", nil, nil, "/a", nil, nil, nil).to_s)
  end

  def test_build_ftp_still_checks_components
    assert_raise(URI::InvalidComponentError) { URI::FTP.build(host: "h", path: "a", typecode: "x") }
    assert_raise(URI::InvalidComponentError) { URI::FTP.build(host: "h", path: "a", typecode: "I") }
    assert_raise(URI::InvalidComponentError) { URI::FTP.build(host: "a b", path: "a") }
    assert_raise(URI::InvalidComponentError) { URI::FTP.build(host: "h", port: 70000, path: "a") }
  end

  def test_build_ftp_follows_uri_parser
    URI.parser = URI::RFC3986_PARSER
    uri = URI::FTP.build(host: "H", path: "a/./b", typecode: "i")
    assert_same(URI::RFC3986_PARSER, uri.parser)
    assert_equal("ftp://H/a/./b;type=i", uri.to_s)
  end

  def test_parse_mailto_is_not_validated_by_mailto_rules
    assert_equal("mailto:/example.com/", URI::WHATWG_PARSER.parse("mailto:/example.com/").to_s)
    assert_equal("mailto:a@example.com?subject=x", URI::WHATWG_PARSER.parse("mailto:a@example.com?subject=x").to_s)
    assert_equal("mailto://h:8080/p?q#f", URI::WHATWG_PARSER.parse("mailto://h:8080/p?q#f").to_s)
  end

  def test_parse_ldap_keeps_port_389
    uri = URI::WHATWG_PARSER.parse("ldap://h:389/x")
    assert_equal(["ldap://h:389/x", 389], [uri.to_s, uri.port])
  end

  def test_join_uses_the_same_classes
    assert_instance_of(URI::Generic, URI::WHATWG_PARSER.join("http://a/", "mailto:x"))
    assert_instance_of(URI::HTTPS, URI::WHATWG_PARSER.join("http://a/", "https://b/"))
  end

  def test_rfc3986_parser_still_uses_scheme_classes
    assert_instance_of(URI::MailTo, URI::RFC3986_PARSER.parse("mailto:a@example.com"))
    assert_instance_of(URI::FTP, URI::RFC3986_PARSER.parse("ftp://h/"))
  end

  def test_rfc3986_parser_still_rejects_stray_percent_in_query
    assert_raise(URI::InvalidURIError) { URI::RFC3986_PARSER.parse("http://h/?%GH") }
  end

  # --- URIs built without a parser -----------------------------------
  # URI::Generic.build, URI::Generic.new and the classes of URL Standard
  # schemes build an absolute URI as a URL, as if its string were parsed.

  def test_build_http_is_a_url
    uri = URI::HTTP.build(host: "EXAMPLE.com", path: "/a/../b")
    assert_instance_of(URI::HTTP, uri)
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal("http://example.com/b", uri.to_s)
    assert_equal(URI("http://example.com/b"), uri)
  end

  def test_build_http_host_is_parsed_by_the_url_standard
    assert_equal("127.0.0.1", URI::HTTP.build(host: "0x7f.1").host)
  end

  def test_build_http_with_userinfo_query_and_fragment
    uri = URI::HTTP.build(userinfo: "u:p", host: "h", path: "/p", query: "a=b", fragment: "f")
    assert_equal("http://u:p@h/p?a=b#f", uri.to_s)
    assert_equal(["u", "p"], [uri.user, uri.password])
  end

  def test_build_http_port_boundaries
    assert_equal(["http://h/", 80], [URI::HTTP.build(host: "h", port: 80).to_s, URI::HTTP.build(host: "h", port: 80).port])
    assert_equal("http://h:0/", URI::HTTP.build(host: "h", port: 0).to_s)
    assert_equal("http://h:81/", URI::HTTP.build(host: "h", port: 81).to_s)
    assert_equal("http://h:65535/", URI::HTTP.build(host: "h", port: 65535).to_s)
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: "h", port: 65536) }
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: "h", port: 70000) }
  end

  def test_build_other_url_standard_classes
    assert_equal(["https://h/", 443], [URI::HTTPS.build(host: "H", port: 443).to_s, URI::HTTPS.build(host: "H", port: 443).port])
    assert_equal("ws://h/a/", URI::WS.build(host: "H", path: "/a/.").to_s)
    assert_equal("wss://h/", URI::WSS.build(host: "H").to_s)
    assert_equal("file:///b", URI::File.build(path: "/a/../b").to_s)
    [URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      assert_same(URI::WHATWG_PARSER, klass.build(host: "h").parser, klass.name)
    end
    assert_same(URI::WHATWG_PARSER, URI::File.build(path: "/").parser)
  end

  def test_build_generic_absolute_is_a_url
    uri = URI::Generic.build(scheme: "foo", host: "H", path: "/a/../b")
    assert_instance_of(URI::Generic, uri)
    assert_same(URI::WHATWG_PARSER, uri.parser)
    # A host of a scheme that is not special is opaque, so is not
    # lowercased.
    assert_equal("foo://H/b", uri.to_s)
  end

  def test_build_generic_opaque_is_a_url
    uri = URI::Generic.build(scheme: "mailto", opaque: "a@example.com")
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal("mailto:a@example.com", uri.to_s)
  end

  def test_new_generic_absolute_is_a_url_and_keeps_its_class
    uri = URI::Generic.new("http", nil, "EXAMPLE.com", nil, nil, "/", nil, nil, nil)
    assert_instance_of(URI::Generic, uri)
    assert_equal("http://example.com/", uri.to_s)
    assert_equal(URI("http://example.com/"), uri)
  end

  def assert_rfc3986_uri(expected, uri, message = expected.to_s)
    assert_same(URI::RFC3986_PARSER, uri.parser, message)
    assert_equal(false, uri.__send__(:whatwg_url?), message)
    assert_instance_of(expected.class, uri, message)
    assert_equal(expected.to_s, uri.to_s, message)
    assert_equal(expected, uri, message)
  end

  # A special URL other than a file URL has a host, so a URI of such a
  # scheme without a host is no URL. It is a URI of RFC 3986, as one
  # built with URI::RFC3986_PARSER, as a relative URI is.
  def test_new_special_without_a_host_is_an_rfc3986_uri
    [[URI::HTTP, "http"], [URI::HTTPS, "https"], [URI::WS, "ws"], [URI::WSS, "wss"], [URI::Generic, "http"],
     [URI::Generic, "HTTP"], [URI::Generic, "ws"], [URI::Generic, "ftp"]].each do |klass, scheme|
      [[nil, nil, nil, nil, "", nil, nil], [nil, "", nil, nil, "", nil, nil], [nil, nil, nil, nil, "/a", "q", "f"],
       [nil, "", nil, nil, "/a", nil, nil], [nil, nil, nil, nil, "//a/b", nil, nil], [nil, nil, "8080", nil, "/a", nil, nil],
       ["u:p", nil, nil, nil, "/a", nil, nil]].each do |userinfo, host, port, registry, path, query, fragment|
        args = [scheme, userinfo, host, port, registry, path, nil, query, fragment]
        message = "#{klass} #{args.inspect}"
        begin
          expected = klass.new(*args, URI::RFC3986_PARSER)
        rescue URI::InvalidComponentError
          assert_raise(URI::InvalidComponentError, message) { klass.new(*args) }
          next
        end
        assert_rfc3986_uri(expected, klass.new(*args), message)
      end
    end
  end

  def test_build_special_without_a_host_is_an_rfc3986_uri
    [URI::HTTP, URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      [{path: "/a"}, {path: "/a", query: "q"}, {host: "", path: "/a"}, {path: "/a", fragment: "f"}, {}].each do |args|
        scheme = klass.name[/\w+\z/].downcase
        begin
          expected = klass.new(scheme, nil, args[:host], nil, nil, args[:path] || "", nil, args[:query], args[:fragment],
                               URI::RFC3986_PARSER, true)
        rescue URI::InvalidComponentError
          # URI::HTTP has rejected the empty host, as before.
          assert_raise(URI::InvalidComponentError, "#{klass} #{args}") { klass.build(args) }
          next
        end
        assert_rfc3986_uri(expected, klass.build(args), "#{klass} #{args}")
      end
    end
    assert_rfc3986_uri(URI::Generic.new("http", nil, nil, nil, nil, "", nil, nil, nil, URI::RFC3986_PARSER, true),
                       URI::Generic.build(scheme: "http"))
  end

  # The examples of URI::HTTP#request_uri and URI::WS#request_uri.
  def test_request_uri_of_a_built_uri_without_a_host
    [URI::HTTP, URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      assert_equal("/foo/bar?test=true", klass.build(path: "/foo/bar", query: "test=true").request_uri, klass.name)
      assert_equal("/", klass.build(path: "").request_uri, klass.name)
    end
  end

  def test_ftp_without_a_host_is_an_rfc3986_uri
    expected = URI::FTP.new("ftp", nil, nil, nil, nil, "/a;type=i", nil, nil, nil, URI::RFC3986_PARSER, true) rescue nil
    if expected
      assert_rfc3986_uri(expected, URI::FTP.new("ftp", nil, nil, nil, nil, "/a;type=i", nil, nil, nil))
    else
      assert_raise(URI::InvalidComponentError) { URI::FTP.new("ftp", nil, nil, nil, nil, "/a;type=i", nil, nil, nil) }
    end
  end

  # A special URL with a host is still a URL.
  def test_build_special_with_a_host_is_a_url
    [URI::HTTP, URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      uri = klass.build(host: "H", path: "/a/../b")
      assert_same(URI::WHATWG_PARSER, uri.parser, klass.name)
      assert_equal("h", uri.host, klass.name)
      assert_equal("/b", uri.path, klass.name)
    end
    assert_same(URI::WHATWG_PARSER, URI::FTP.build(host: "h", path: "a").parser)
  end

  def test_build_that_is_not_a_url_raises
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: "a%00b") }
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: "1.2.3.256") }
  end

  def test_build_without_host_is_not_read_as_another_host
    # The string of the URI, "http:/a", would be read as http://a/.
    [URI::HTTP, URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      uri = klass.build(path: "/a")
      assert_equal([nil, "/a", URI::RFC3986_PARSER], [uri.host, uri.path, uri.parser], klass.name)
    end
    uri = URI::Generic.build(scheme: "http", path: "/a")
    assert_equal(["http:/a", nil, URI::RFC3986_PARSER], [uri.to_s, uri.host, uri.parser])
    uri = URI::Generic.new("http", nil, nil, nil, nil, "//a/b", nil, nil, nil)
    assert_equal([nil, "//a/b", URI::RFC3986_PARSER], [uri.host, uri.path, uri.parser])
  end

  # The string of a URI without a host whose path starts with "//" keeps
  # the empty authority, "foo:////a/b", so a URL that is not special
  # reads the path as it is, with an empty host.
  def test_build_without_host_with_a_path_of_two_slashes
    uri = URI::Generic.new("foo", nil, nil, nil, nil, "//a/b", nil, nil, nil)
    assert_equal(["foo:////a/b", "", "//a/b", URI::WHATWG_PARSER], [uri.to_s, uri.host, uri.path, uri.parser])
    assert_equal(URI("foo:////a/b"), uri)
  end

  def test_build_without_host_that_is_read_as_it_is
    assert_equal("foo:/a", URI::Generic.build(scheme: "foo", path: "/a").to_s)
    assert_equal("foo:a", URI::Generic.build(scheme: "foo", opaque: "a").to_s)
    # A file URL without a host has the empty host.
    uri = URI::File.build(path: "/a")
    assert_equal(["file:///a", ""], [uri.to_s, uri.host])
    assert_equal("file:///a", URI::Generic.new("file", nil, nil, nil, nil, "/a", nil, nil, nil).to_s)
  end

  def test_build_without_host_follows_uri_parser
    URI.parser = URI::RFC3986_PARSER
    assert_equal("http:/a", URI::HTTP.build(path: "/a").to_s)
  end

  def test_build_relative_is_bound_to_rfc3986_parser
    # The URL Standard has no relative URL without a base.
    [URI::Generic.build(path: "/a"), URI::Generic.build(path: "../a", query: "q"),
     URI::Generic.new(nil, nil, nil, nil, nil, "../a", nil, nil, nil)].each do |uri|
      assert_predicate(uri, :relative?)
      assert_same(URI::RFC3986_PARSER, uri.parser, uri.to_s)
    end
  end

  def test_build_relative_resolves_against_a_url
    assert_equal("http://h/a", URI("http://h/b/c").merge(URI::Generic.build(path: "../a")).to_s)
    assert_equal("http://h/a", URI::Generic.build(path: "../a").merge("http://h/a").to_s)
  end

  def test_build_classes_of_other_schemes_stay_rfc3986
    # URI::MailTo and URI::LDAP follow their own RFCs, and the URL
    # Standard gives their schemes URI::Generic.
    mailto = URI::MailTo.build(["a@example.com", [["subject", "x"]]])
    assert_same(URI::RFC3986_PARSER, mailto.parser)
    assert_equal("a@example.com", mailto.to)
    ldap = URI::LDAP.build(host: "h", dn: "/dc=example", scope: "one")
    assert_same(URI::RFC3986_PARSER, ldap.parser)
    assert_equal(["dc=example", "one", 389], [ldap.dn, ldap.scope, ldap.port])
  end

  def test_build_follows_uri_parser
    URI.parser = URI::RFC3986_PARSER
    uri = URI::HTTP.build(host: "0x7f.1", path: "/a/../b")
    assert_same(URI::RFC3986_PARSER, uri.parser)
    assert_equal("http://0x7f.1/a/../b", uri.to_s)
    assert_same(URI::RFC3986_PARSER, URI::Generic.new("http", nil, "h", nil, nil, "/", nil, nil, nil).parser)

    # As before URI::WHATWG_PARSER became the default, a URI is built
    # with URI::RFC3986_PARSER for any parser but it.
    URI.parser = URI::RFC2396_PARSER
    assert_same(URI::RFC3986_PARSER, URI::HTTP.build(host: "h").parser)

    URI.parser = URI::DEFAULT_PARSER
    assert_equal("127.0.0.1", URI::HTTP.build(host: "0x7f.1").host)
  end

  # A URI that a version with RFC3986_PARSER as the default dumped has no
  # parser, which meant RFC3986_PARSER, and is not a URL.
  def old_dumped_uri(str)
    uri = URI::RFC3986_PARSER.parse(str)
    uri.instance_variable_set(:@parser, nil)
    Marshal.load(Marshal.dump(uri))
  end

  def test_uri_without_parser_that_is_not_a_url_is_of_rfc3986
    uri = old_dumped_uri("http://h/a")
    assert_same(URI::RFC3986_PARSER, uri.parser)
    assert_equal(URI::RFC3986_PARSER.parse("http://h/a"), uri)
    assert_not_equal(URI("http://h/a"), uri)
    assert_raise(URI::InvalidComponentError) { uri.host = "a b" }
    merged = uri.merge("/x")
    assert_equal("http://h/x", merged.to_s)
    assert_same(URI::RFC3986_PARSER, merged.parser)
    assert_equal("x", old_dumped_uri("http://h/a").route_to("http://h/x").to_s)
  end

  # A parsed URL has the instance variables of a URI of RFC3986_PARSER, as
  # each one makes a copy of a URI slower. A URL of DEFAULT_PARSER not
  # known to be of the class of its scheme, which is not parsed, also has
  # @scheme_class_unknown.
  def test_url_has_the_instance_variables_of_an_rfc3986_uri
    parser = URI::WHATWG_Parser.new
    ["http://u:p@h:8080/a?q#f", "https://h/", "ftp://h/a;type=i", "file:///a", "foo://h/a", "foo:a"].each do |str|
      expected = URI::RFC3986_PARSER.parse(str).instance_variables.sort
      [URI(str), parser.parse(str), URI(str).dup, Marshal.load(Marshal.dump(URI(str))), URI(str).merge("#x")].each do |uri|
        assert_true(uri.__send__(:whatwg_url?), str)
        assert_equal(expected, uri.instance_variables.sort, str)
      end
    end
    built = [URI::HTTP.build(host: "h", path: "/a"), URI::Generic.new("foo", nil, "h", nil, nil, "/a", nil, nil, nil),
             URI("http://h/a").tap { |u| u.scheme = "https" }]
    built.each do |uri|
      assert_true(uri.__send__(:whatwg_url?), uri.to_s)
      expected = URI::RFC3986_PARSER.parse(uri.to_s).instance_variables + [:@scheme_class_unknown]
      assert_equal(expected.sort, uri.instance_variables.sort, uri.to_s)
    end
    uri = URI::HTTP.new("http", nil, "h", nil, nil, "/a", nil, nil, nil, parser)
    assert_true(uri.__send__(:whatwg_url?))
    assert_equal(URI::RFC3986_PARSER.parse(uri.to_s).instance_variables.sort, uri.instance_variables.sort)
  end

  # A URL of another instance of URI::WHATWG_Parser keeps it, and is a URL
  # from the start of its setters, unlike a URI that is being built.
  def test_url_of_another_whatwg_parser
    parser = URI::WHATWG_Parser.new
    [parser.parse("http://h/a"), URI::HTTP.new("http", nil, "0x7f.1", nil, nil, "/a", nil, nil, nil, parser),
     Marshal.load(Marshal.dump(parser.parse("http://h/a")))].each do |uri|
      assert_true(uri.__send__(:whatwg_url?))
      assert_instance_of(URI::WHATWG_Parser, uri.parser)
      uri.host = "0x7f.2"
      assert_equal("127.0.0.2", uri.host)
    end
    uri = URI::Generic.new(nil, nil, nil, nil, nil, "a", nil, nil, nil, parser)
    assert_false(uri.__send__(:whatwg_url?))
    assert_same(URI::RFC3986_PARSER, uri.parser)
  end

  def test_dumped_url_keeps_its_parser
    uri = Marshal.load(Marshal.dump(URI("http://h/a")))
    assert_same(URI::WHATWG_PARSER, uri.parser)
    assert_equal(URI("http://h/a"), uri)
    uri = Marshal.load(Marshal.dump(URI::HTTP.build(host: "h", path: "/a")))
    assert_same(URI::WHATWG_PARSER, uri.parser)
  end

  def test_new_with_explicit_whatwg_parser_is_as_without_parser
    [URI::WHATWG_PARSER, URI::DEFAULT_PARSER].each do |parser|
      uri = URI::HTTP.new("http", nil, "0x7f.1", nil, nil, "/a/../b", nil, nil, nil, parser)
      assert_equal("http://127.0.0.1/b", uri.to_s)
      assert_same(URI::WHATWG_PARSER, uri.parser)
      assert_equal(URI("http://127.0.0.1/b"), uri)
      assert_equal(URI::HTTP.build(host: "0x7f.1", path: "/a/../b"), uri)
    end
  end

  def test_new_with_explicit_whatwg_parser_checked
    uri = URI::HTTP.new("http", nil, "EXAMPLE.com", nil, nil, "/a", nil, nil, nil, URI::WHATWG_PARSER, true)
    assert_equal("http://example.com/a", uri.to_s)
    assert_same(URI::WHATWG_PARSER, uri.parser)
    # As without a parser, a URI without a host is no URL.
    uri = URI::HTTP.new("http", nil, nil, nil, nil, "/a", nil, nil, nil, URI::WHATWG_PARSER)
    assert_equal(["http:/a", nil, URI::RFC3986_PARSER], [uri.to_s, uri.host, uri.parser])
  end

  def test_new_relative_with_explicit_whatwg_parser_is_bound_to_rfc3986_parser
    uri = URI::Generic.new(nil, nil, nil, nil, nil, "../a", nil, nil, nil, URI::WHATWG_PARSER)
    assert_predicate(uri, :relative?)
    assert_same(URI::RFC3986_PARSER, uri.parser)
  end

  def test_new_non_url_class_with_explicit_whatwg_parser_is_bound_to_rfc3986_parser
    uri = URI::LDAP.new("ldap", nil, "h", nil, nil, "/", nil, nil, nil, URI::WHATWG_PARSER)
    assert_same(URI::RFC3986_PARSER, uri.parser)
  end

  class SubclassOfWHATWGParser < URI::WHATWG_Parser
  end

  def test_new_with_subclass_of_whatwg_parser_is_bound_to_it
    parser = SubclassOfWHATWGParser.new
    uri = URI::HTTP.new("http", nil, "0x7f.1", nil, nil, "/a", nil, nil, nil, parser)
    assert_equal("http://127.0.0.1/a", uri.to_s)
    assert_same(parser, uri.parser)
  end

  def test_build_with_subclass_of_whatwg_parser_as_uri_parser_is_bound_to_it
    parser = SubclassOfWHATWGParser.new
    URI.parser = parser
    uri = URI::HTTP.build(host: "0x7f.1", path: "/a")
    assert_equal("http://127.0.0.1/a", uri.to_s)
    assert_same(parser, uri.parser)
    parsed = URI("http://0x7f.1/a")
    assert_same(parser, parsed.parser)
    assert_equal(parsed, uri)
  ensure
    URI.parser = URI::DEFAULT_PARSER
  end

  # 1: a scheme the URL Standard does not read as one
  def test_new_with_scheme_not_read_as_scheme_raises
    ["a/b", "1a", "a b", "a:b"].each do |scheme|
      assert_raise(URI::InvalidComponentError, scheme.dump) do
        URI::Generic.new(scheme, nil, nil, nil, nil, "p", nil, nil, nil)
      end
    end
  end

  def test_new_with_scheme_not_read_as_scheme_and_host_raises
    assert_raise(URI::InvalidComponentError) do
      URI::Generic.new("a/b", nil, "h", nil, nil, "/p", nil, nil, nil)
    end
  end

  def test_new_with_boundary_schemes
    assert_equal("a:p", URI::Generic.new("a", nil, nil, nil, nil, "p", nil, nil, nil).to_s)
    assert_equal("a+-.1:p", URI::Generic.new("a+-.1", nil, nil, nil, nil, "p", nil, nil, nil).to_s)
  end

  # A URI without a host of a special scheme other than file is no URL,
  # so its string, which could be read with a host, is not read.
  def test_build_without_host_is_not_read_with_a_host
    ["/a", "//a/b", "/a:b@c"].each do |path|
      uri = URI::Generic.new("http", nil, nil, nil, nil, path, nil, nil, nil)
      assert_equal([nil, path, URI::RFC3986_PARSER], [uri.host, uri.path, uri.parser], path)
    end
  end

  # The string of a URI built without a parser may be read with its
  # components moved into others, as a "/" in its userinfo ends the
  # authority, so that the URL would have another host than the one given.
  # Such components make no URL of them.
  def test_new_whose_components_are_read_as_others_raises
    [
      ["http", "evil.com/", "good.com", nil, "/a", nil, nil],    # userinfo into the host
      ["http", "a/@b", "good.com", nil, "/a", nil, nil],         # userinfo into the host and the path
      ["http", nil, "evil.com@good.com", nil, "/a", nil, nil],   # host into the userinfo
      ["http", nil, "good.com/x", nil, "/a", nil, nil],          # host into the path
      ["http", nil, "good.com/x?", nil, "/a", nil, nil],         # host into the path and the query
      ["http", nil, "good.com?x", nil, "/a", nil, nil],          # host into the query
      ["http", nil, "good.com#x", nil, "/a", nil, nil],          # host into the fragment
      ["http", nil, "good.com:81", nil, "/a", nil, nil],         # host into the port
      ["http", nil, "h?x", nil, "/a", "q", nil],                 # host into the query of a URI with one
      ["http", nil, "h#x", nil, "/a", nil, "f"],                 # host into the fragment of a URI with one
      ["http", "u", "a@b", nil, "/a", nil, nil],                 # host into the userinfo of a URI with one
      ["http", nil, "a\\b", nil, "/a", nil, nil],                # "\\" ends the host of a special URL
      ["http", nil, "h", nil, "/a?b", nil, nil],                 # path into the query
      ["http", nil, "h", nil, "/a#b", nil, nil],                 # path into the fragment
      ["http", nil, "h", nil, "/a#b", "q", nil],                 # query into the fragment
      ["file", nil, "h/x", nil, "/a", nil, nil],                 # host of a file URL into the path
      ["foo", nil, "h/x", nil, "/a", nil, nil],                  # opaque host into the path
      ["foo", "evil.com/", "good.com", nil, "/a", nil, nil],     # userinfo of a URL that is not special
      ["foo", nil, "h", nil, "/a?b", nil, nil],                  # path of a URL that is not special
    ].each do |scheme, userinfo, host, port, path, query, fragment|
      args = [scheme, userinfo, host, port, nil, path, nil, query, fragment]
      assert_raise(URI::InvalidComponentError, args.inspect) { URI::Generic.new(*args) }
    end
    klass_args = ["http", "evil.com/", "good.com", nil, nil, "/a", nil, nil, nil]
    [URI::HTTP, URI::HTTPS, URI::WS, URI::WSS, URI::FTP].each do |klass|
      args = klass_args.dup
      args[0] = klass.name.split("::").last.downcase
      assert_raise(URI::InvalidComponentError, klass.name) { klass.new(*args) }
    end
  end

  # Components that a URL serializes in another way, which are read as
  # the same components, are taken.
  def test_new_whose_components_are_read_as_themselves
    [
      [["http", "", "h", nil, "/a", nil, nil], "http://h/a"],                # an empty userinfo is not serialized
      [["http", "u:", "h", nil, "/a", nil, nil], "http://u@h/a"],            # nor an empty password
      [["http", "a@b", "h", nil, "/a", nil, nil], "http://a%40b@h/a"],        # the last "@" ends the userinfo
      [["http", nil, "h", nil, "/a", "", ""], "http://h/a?#"],               # an empty query and fragment
      [["http", nil, "h", 80, "/a", nil, nil], "http://h/a"],                # the default port
      [["http", nil, "h", 8080, "/a", nil, nil], "http://h:8080/a"],
      [["http", nil, "EXAMPLE.com", nil, "/a", nil, nil], "http://example.com/a"],
      [["http", nil, "0x7f.1", nil, "/a", nil, nil], "http://127.0.0.1/a"],
      [["http", nil, "ex%61mple.com", nil, "/a", nil, nil], "http://example.com/a"],
      [["http", nil, "[0:0::1]", nil, "/a", nil, nil], "http://[::1]/a"],
      [["http", nil, "h", nil, "/a b", "q r", "f g"], "http://h/a%20b?q%20r#f%20g"],
      [["http", nil, "h", nil, "/a", "b?c", "d#e"], "http://h/a?b?c#d#e"],     # "?" in a query, "#" in a fragment
      [["http", nil, "h", nil, "/a", "q#f", nil], "http://h/a?q%23f"],        # Generic#query= encodes "#"
      [["file", nil, "LOCALHOST", nil, "/a", nil, nil], "file:///a"],
      [["foo", nil, "H", nil, "/a", nil, nil], "foo://H/a"],
    ].each do |(scheme, userinfo, host, port, path, query, fragment), expected|
      uri = URI::Generic.new(scheme, userinfo, host, port, nil, path, nil, query, fragment)
      assert_equal([expected, URI::WHATWG_PARSER], [uri.to_s, uri.parser], expected)
    end
    uri = URI::Generic.new("http", nil, "\u{65E5}\u{672C}\u{8A9E}.jp", nil, nil, "/a", nil, nil, nil)
    assert_equal("http://xn--wgv71a119e.jp/a", uri.to_s)
  end

  def test_new_with_explicit_parser_is_not_converted
    uri = URI::HTTP.new("http", nil, "0x7f.1", nil, nil, "/a/../b", nil, nil, nil, URI::RFC3986_PARSER)
    assert_same(URI::RFC3986_PARSER, uri.parser)
    assert_equal("http://0x7f.1/a/../b", uri.to_s)
  end

  def test_build_still_checks_components
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: "a b") }
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: "h", path: "rel") }
  end

  # A URI built without a parser checks its host by the URL Standard, as
  # its string is read as a URL, so an internationalized domain name is a
  # host.
  def test_build_with_internationalized_domain_name
    uri = URI::HTTP.build(host: "\u{65E5}\u{672C}\u{8A9E}.jp", path: "/a")
    assert_equal(["http://xn--wgv71a119e.jp/a", "xn--wgv71a119e.jp"], [uri.to_s, uri.host])
    assert_equal(URI("http://\u{65E5}\u{672C}\u{8A9E}.jp/a"), uri)
    assert_equal("http://xn--wgv71a119e.jp/", URI::HTTP.build(host: "\u{65E5}\u{672C}\u{8A9E}.jp").to_s)
    # IDNA maps a full-width letter and an upper-case letter.
    assert_equal("example.com", URI::HTTP.build(host: "\u{FF25}XAMPLE.com").host)
  end

  def test_build_other_url_classes_with_internationalized_domain_name
    host = "\u{65E5}\u{672C}.jp"
    [URI::HTTPS, URI::WS, URI::WSS].each do |klass|
      assert_equal("xn--wgv71a.jp", klass.build(host: host).host, klass.name)
    end
    assert_equal("file://xn--wgv71a.jp/a", URI::File.build(host: host, path: "/a").to_s)
    assert_equal("http://xn--wgv71a.jp/", URI::Generic.build(scheme: "http", host: host, path: "/").to_s)
    assert_equal("http://xn--wgv71a.jp/", URI::Generic.new("http", nil, host, nil, nil, "/", nil, nil, nil, nil, true).to_s)
  end

  def test_build_not_special_with_host_of_url_standard
    # A URL that is not special has an opaque host, which is
    # percent-encoded.
    assert_equal("foo://%E6%97%A5.jp/", URI::Generic.build(scheme: "foo", host: "\u{65E5}.jp", path: "/").to_s)
    assert_equal("foo://a%zzb/", URI::Generic.build(scheme: "foo", host: "a%zzb", path: "/").to_s)
  end

  def test_build_with_ipv6_host_of_url_standard
    assert_equal("http://[::1]/", URI::HTTP.build(host: "[0::1]").to_s)
    # A host with ":" is an IPv6 address, as by URI::Generic#hostname=.
    assert_equal("http://[::1]/", URI::HTTP.build(host: "0::1").to_s)
  end

  def test_build_with_host_that_url_standard_rejects_raises
    ["a b", "a/b", "a?b", "a#b", "a@b", "a:b", "a%zzb", "a%", "a\\b", "a<b", "a^b", "a|b", "[::1",
     "1.2.3.256", "0x100000000", "\u{FFFD}.jp", "xn--\u{65E5}", "a\u{0000}b", "a\u{05D0}", "", "[::1]/x]", "[v1.a]", "a\u{FF0F}b", "a\u{FF1F}b", "%2F", "a\tb", "a\nb"].each do |host|
      assert_raise(URI::InvalidComponentError, host.dump) { URI::HTTP.build(host: host, path: "/") }
    end
    assert_raise(URI::InvalidComponentError) { URI::Generic.build(scheme: "foo", host: "a b", path: "/") }
  end

  def test_build_with_internationalized_domain_name_by_rfc3986_raises
    host = "\u{65E5}.jp"
    # A URI that does not become a URL checks its host by RFC 3986.
    assert_raise(URI::InvalidComponentError) { URI::Generic.build(host: host, path: "/") }
    assert_raise(URI::InvalidComponentError) { URI::LDAP.build(host: host) }
    assert_raise(URI::InvalidComponentError) do
      URI::HTTP.new("http", nil, host, nil, nil, "/", nil, nil, nil, URI::RFC3986_PARSER, true)
    end
    URI.parser = URI::RFC3986_PARSER
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: host) }
  end

  def test_build_with_internationalized_domain_name_still_checks_other_components
    host = "\u{65E5}.jp"
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: host, path: "rel") }
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: host, path: "/\u{65E5}") }
    assert_raise(URI::InvalidComponentError) { URI::HTTP.build(host: host, port: 70000) }
  end

  # --- host: opaque host ---------------------------------------------
  # https://url.spec.whatwg.org/#concept-opaque-host-parser

  def test_split_opaque_host_is_not_lowercased
    assert_equal("EXAMPLE.com", split("foo://EXAMPLE.com/")[HOST])
  end

  def test_split_opaque_host_is_not_percent_decoded
    assert_equal("ex%61mple", split("foo://ex%61mple/")[HOST])
    assert_equal("a%zzb", split("foo://a%zzb/")[HOST])
    assert_equal("a%", split("foo://a%/")[HOST])
  end

  def test_split_opaque_host_with_forbidden_host_code_point_fails
    ["\x00", " ", "<", ">", "[", "]", "^", "|"].each do |c|
      assert_raise(URI::InvalidURIError, c.dump) { split("foo://a#{c}b/") }
    end
  end

  def test_split_opaque_host_percent_encodes_c0_controls_and_non_ascii
    assert_equal("a%01b", split("foo://a\x01b/")[HOST])
    assert_equal("a%1Fb", split("foo://a\x1Fb/")[HOST])
    assert_equal("a%7Fb", split("foo://a\x7Fb/")[HOST])
    assert_equal("a%C2%80b", split("foo://a\u0080b/")[HOST])
    assert_equal("%C3%A9", split("foo://\u00E9/")[HOST])
    assert_equal("%F0%9F%98%80", split("foo://\u{1F600}/")[HOST])
  end

  def test_split_opaque_host_keeps_printable_ascii
    assert_equal("a!~%$b", split("foo://a!~%$b/")[HOST])
  end

  def test_split_authority_in_linear_time
    pre = ->(n) { "http:" + "/" * n + "a@" * n + "host/" }
    assert_linear_performance((1..4).map { |i| 10**i }, pre: pre) do |uri|
      split(uri)
    end
  end
end
