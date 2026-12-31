# frozen_string_literal: true
require 'test/unit'
require 'uri'

# URI::WHATWG_Parser#quick_build_components makes the URL of a URI built
# without a parser from its components, for components that the setters of
# URI::Generic leave as they are. It must make the same URL as #adopt,
# which reads the string of the URI, or return nil to leave the URI to it.
class URI::TestWHATWGQuickBuild < Test::Unit::TestCase
  # A parser that makes every URL through #adopt.
  class SlowParser < URI::WHATWG_Parser
    private

    def quick_build_components(*)
      nil
    end
  end

  SLOW = SlowParser.new
  CLASSES = [URI::Generic, URI::HTTP, URI::HTTPS, URI::WS, URI::WSS, URI::FTP, URI::File].freeze

  # The URI that +klass+.new makes of +components+, or the class and the
  # message of the error that it raises.
  def made(klass, components, parser, arg_check)
    uri = klass.new(*components, parser, arg_check)
    [
      uri.class, uri.to_s, uri.component.map { |c| uri.__send__(c) },
      uri.user, uri.password, uri.__send__(:whatwg_url?),
      %i[@scheme @user @password @host @path @query @opaque @fragment].map { |v|
        value = uri.instance_variable_get(v)
        value && [value.frozen?, value.encoding]
      },
    ]
  rescue StandardError => e
    [e.class, e.message]
  end

  def assert_same_as_adopt(klass, components, message = nil)
    message = "#{klass}.new(#{components.inspect})#{" #{message}" if message}"
    copies = components.map { |c| c.is_a?(String) ? c.dup : c }
    [true, false].each do |arg_check|
      expected = made(klass, components.map { |c| c.is_a?(String) ? c.dup : c }, SLOW, arg_check)
      actual = made(klass, copies, nil, arg_check)
      assert_equal(expected, actual, "#{message}, arg_check: #{arg_check}")
    end
    copies.each do |c|
      assert_not_predicate(c, :frozen?, "#{message} froze a component given") if c.is_a?(String)
    end
  end

  BASE = ["http", nil, "example.com", nil, nil, "/a", nil, "b", nil].freeze

  def assert_each_value(index, values)
    CLASSES.each do |klass|
      values.each do |value|
        components = BASE.dup
        components[index] = value
        components[0] = klass == URI::Generic ? "http" : klass.name.split("::").last.downcase
        assert_same_as_adopt(klass, components)
      end
    end
  end

  # --- each component ------------------------------------------------

  def test_schemes
    %w[http HTTP Http https ws wss ftp file foo FOO a+b-c.d].each do |scheme|
      [URI::Generic, URI::HTTP].each do |klass|
        components = BASE.dup
        components[0] = scheme
        assert_same_as_adopt(klass, components)
      end
    end
    ["1a", "", "a b", "a:b", "a/b"].each do |scheme|
      components = BASE.dup
      components[0] = scheme
      assert_same_as_adopt(URI::Generic, components)
    end
  end

  def test_userinfo
    assert_each_value(1, [
      nil, "", "u", "u:p", ":p", "u:", ":", "u:p:q", "u::", "a;b=c", "u:p;q=r",
      "%41", "%4", "%zz", "u@", "u/p", "u p", "ué", "!$&'()*+,-._~",
      "a" * 100,
    ])
  end

  def test_hosts
    assert_each_value(2, [
      "example.com", "EXAMPLE.com", "a", "a.", "a..b", ".a", "-a", "a_b", "a-b.c",
      "127.0.0.1", "0x7f.1", "1.2.3", "255.255.255.255", "256.0.0.0",
      "4294967295", "4294967296", "0x", "1.", "1..", "09", "a.1", "1.a",
      "ex%61mple.com", "%41", "%zz", "a%20b", "%C3%A9", "xn--a", "xn--nxasmq6b",
      "[::1]", "::1", "[::FFFF:1.2.3.4]", "[1:2:3:4:5:6:7:8]", "[1::2::3]",
      "[v1.a]", "a;b", "a!b", "a~b", "a b", "a<b", "a^b", "é", "",
    ])
  end

  def test_ports
    assert_each_value(3, [
      nil, "", 0, 1, 21, 80, 443, 8080, 65535, 65536, -1, 2**64,
      "0", "21", "80", "443", "080", "0080", "8080", "65535", "65536", "99999999999",
      " 81", "81 ", "a", "-1",
    ])
  end

  def test_paths
    assert_each_value(5, [
      nil, "", "/", "/a", "a", "//a", "///", "/a/", "/a/./b/../c", "/.", "/..", "/a/..",
      "/%2e", "/%2E%2e/a", "/a%2", "/a%zz", "/a%20b", "/a b", "/a\\b", "/a?b", "/a#b",
      "/a:b@c;d=e", "/C:", "/c|/a", "/é", "/!$&'()*+,-._~",
      "/" + "a/" * 600 + "..",
    ])
  end

  def test_queries
    assert_each_value(7, [
      nil, "", "a", "a=b&c=d", "a?b/c", "a'b", "a b", "a\"b", "a<b>", "a#b",
      "a%41", "a%4", "%zz", "a\tb", "aé", "[]\\^{|}`", "a=b".encode("US-ASCII"),
      "a=b".b, "a=b".encode("UTF-16LE"),
    ])
  end

  def test_fragments
    assert_each_value(8, [
      nil, "", "f", "f#g", "f g", "f\"g", "f<g>", "f`g", "f'g", "f%41", "%zz",
      "fé", "f\tg", "!$&'()*+,-./:;=?@[]\\^{|}~",
    ])
  end

  def test_opaque_and_registry
    [[6, "a"], [6, ""], [4, "r"]].each do |index, value|
      CLASSES.each do |klass|
        components = BASE.dup
        components[index] = value
        assert_same_as_adopt(klass, components)
      end
    end
  end

  # --- combinations --------------------------------------------------

  def test_combinations
    schemes = %w[http https ws foo file ftp]
    hosts = [nil, "", "EXAMPLE.com", "0x7f.1", "[::1]", "a;b"]
    ports = [nil, 80, "443", 8080]
    paths = [nil, "", "/a/../b", "//a"]
    queries = [nil, "q'"]
    schemes.product(hosts, ports, paths, queries) do |scheme, host, port, path, query|
      klass = URI.scheme_list[scheme.upcase] || URI::Generic
      [klass, URI::Generic].uniq.each do |k|
        assert_same_as_adopt(k, [scheme, "u:p", host, port, nil, path, nil, query, "f"])
      end
    end
  end

  def test_components_given_as_other_objects
    path = Object.new
    def path.to_str; "/a"; end
    [
      [:http, nil, "example.com", nil, nil, "/a", nil, nil, nil],
      ["http", nil, :host, nil, nil, "/a", nil, nil, nil],
      ["http", nil, "example.com", nil, nil, path, nil, nil, nil],
      ["http", nil, "example.com", nil, nil, "/a", nil, path, nil],
      ["http", ["u", "p"], "example.com", nil, nil, "/a", nil, nil, nil],
      ["http", nil, "example.com", 80.0, nil, "/a", nil, nil, nil],
      ["http", nil, "example.com", nil, nil, Class.new(String).new("/a"), nil, nil, nil],
    ].each do |components|
      assert_same_as_adopt(URI::HTTP, components)
    end
  end

  def test_frozen_components
    assert_same_as_adopt(URI::HTTP, ["http", "u".freeze, "example.com".freeze, "80".freeze, nil, "/a".freeze, nil, "b".freeze, "c".freeze])
  end

  # --- URI::FTP ---------------------------------------------------------

  FTP_BASE = ["ftp", nil, "example.com", nil, nil, "a", nil, nil, nil].freeze

  # The path given to URI::FTP.new is from the login directory, and may
  # end with a typecode.
  def test_ftp_paths
    [
      "", "a", "/a", "a/b", "/a/b", "%2Fa", "/%2Fa", "a/", "a/./b/../c", ".", "..", "/..",
      "a;type=a", "a;type=i", "a;type=d", "a;type=x", "a;type=", "a;type=ii", "a;TYPE=i",
      ";type=i", "/a;type=i", "a;type=i/b", "a;b=c", "a%20b", "a b", "a\\b", "a?b", "a#b",
      "\u{E9}", "a\n/b", "\n/a", "//a", "///a", "a" * 3000,
      "a:b", ":", "a:b/c", "a/b:c", "/a:b", "%2Fa:b", "a%3Ab", "a@b", "a:b;type=i",
    ].each do |path|
      components = FTP_BASE.dup
      components[5] = path
      assert_same_as_adopt(URI::FTP, components)
    end
  end

  def test_ftp_components
    [
      [1, ["u", "u:p", "u:p;q", "u@v", ""]],
      [2, ["EXAMPLE.com", "0x7f.1", "[::1]", "a;b", "", nil, "a b"]],
      [3, [21, "21", 2121, "2121", 0, 65536, "a"]],
      [7, ["q", "q'"]],
      [8, ["f", "f g"]],
    ].each do |index, values|
      values.each do |value|
        ["a", "a;type=i", "/a"].each do |path|
          components = FTP_BASE.dup
          components[index] = value
          components[5] = path
          assert_same_as_adopt(URI::FTP, components)
        end
      end
    end
  end

  # URI::FTP.new with another scheme, whose path RFC 3986 reads otherwise.
  def test_ftp_with_other_schemes
    %w[ftp FTP Ftp http https ws file foo].each do |scheme|
      ["a", "/a", "a;type=i", "", "a:b"].each do |path|
        components = FTP_BASE.dup
        components[0] = scheme
        components[5] = path
        assert_same_as_adopt(URI::FTP, components)
      end
    end
  end

  # A URI::FTP whose components the setters take as they are is made a URL
  # without reading its string.
  def test_ftp_is_made_a_url_without_reading_its_string
    counted = Class.new(URI::WHATWG_Parser) do
      attr_accessor :adopted

      def adopt(uri)
        (@adopted ||= []) << uri.to_s
        super
      end
    end.new
    [
      ["ftp", nil, "example.com", nil, nil, "a", nil, nil, nil],
      ["ftp", "u:p", "example.com", 2121, nil, "/a/b;type=i", nil, nil, nil],
      ["ftp", nil, "example.com", 21, nil, "a;type=d", nil, nil, nil],
    ].each do |components|
      counted.adopted = []
      [true, false].each do |arg_check|
        uri = URI::FTP.new(*components, counted, arg_check)
        assert_predicate(uri, :absolute?)
      end
      assert_equal([], counted.adopted, components.inspect)
    end
  end

  def test_ftp_build_agrees_with_adopt
    [
      {host: "example.com", path: "a"},
      {host: "example.com", path: "/path/file.zip", typecode: "i"},
      {userinfo: "u:p", host: "EXAMPLE.com", port: 2121, path: "a/b", typecode: "a"},
      {host: "example.com", path: "a", typecode: "x"},
      {host: "example.com", path: "a b"},
    ].each do |args|
      [args, args.values_at(:userinfo, :host, :port, :path, :typecode)].each do |given|
        given = Marshal.load(Marshal.dump(given))
        expected = begin
          # URI::FTP.build writes the path and the typecode so.
          path = "/" + given_value(given, :path, 3).sub(/^\//, "%2F")
          typecode = given_value(given, :typecode, 4)
          path += typecode.size == 1 ? ";type=#{typecode}" : typecode if typecode
          URI::FTP.new("ftp", given_value(given, :userinfo, 0), given_value(given, :host, 1),
                       given_value(given, :port, 2), nil, path, nil, nil, nil, SLOW, true).to_s
        rescue StandardError => e
          e.class
        end
        actual = begin
          URI::FTP.build(given).to_s
        rescue StandardError => e
          e.class
        end
        assert_equal(expected, actual, "URI::FTP.build(#{given.inspect})")
      end
    end
  end

  def given_value(given, key, index)
    given.is_a?(Hash) ? given[key] : given[index]
  end

  # --- through build ---------------------------------------------------

  def test_build_agrees_with_adopt
    [
      {host: "example.com", path: "/a", query: "b"},
      {host: "EXAMPLE.com", port: 80, path: "/a/./b", query: "q'", fragment: "f"},
      {userinfo: "u:p;q", host: "0x7f.1", port: "8080"},
      {host: "[::1]"},
    ].each do |args|
      [URI::HTTP, URI::HTTPS, URI::WS, URI::WSS, URI::Generic].each do |klass|
        args = args.merge(scheme: "http") if klass == URI::Generic
        scheme = klass == URI::Generic ? "http" : klass.name.split("::").last.downcase
        expected = klass.new(*URI::Generic::COMPONENT.map { |c| c == :scheme ? scheme : args[c] }, SLOW, true) rescue $!.class
        actual = klass.build(args) rescue $!.class
        assert_equal(expected.to_s, actual.to_s, "#{klass}.build(#{args})")
      end
    end
  end
end
