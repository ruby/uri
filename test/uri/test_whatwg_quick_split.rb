# frozen_string_literal: true
require 'test/unit'
require 'uri'

# URI::WHATWG_Parser#quick_split reads a common URL with one regular
# expression. It must return the same components as the basic URL parser,
# or nil to leave the URL to it.
class URI::TestWHATWGQuickSplit < Test::Unit::TestCase
  P = URI::WHATWG_PARSER

  def quick_split(str)
    P.__send__(:quick_split, str)
  end

  def full_split(str)
    P.__send__(:to_components, P.__send__(:basic_parse, str))
  rescue URI::InvalidURIError
    :invalid
  end

  def assert_same_as_basic_parser(str)
    components = quick_split(str)
    return if components.nil?
    expected = full_split(str)
    assert_equal(expected, components, str.dump)
    assert_utf8_compatible(components, str.dump)
  end

  # The components are ASCII strings in UTF-8, or in US-ASCII as the
  # basic URL parser serializes a port and an IPv4 address.
  def assert_utf8_compatible(components, message)
    components.compact.each do |component|
      assert_include([Encoding::UTF_8, Encoding::US_ASCII], component.encoding, message)
    end
  end

  def assert_quick(str)
    assert_not_nil(quick_split(str), "#{str.dump} is not read by quick_split")
    assert_same_as_basic_parser(str)
  end

  # --- the URLs read quickly -----------------------------------------

  def test_common_urls_are_read_quickly
    [
      "http://www.example.com/path/to/file.html?q=1&r=2#frag",
      "https://example.com/",
      "https://example.com",
      "http://user:pass@example.com:8080/a",
      "http://user@example.com/",
      "http://user:@example.com/",
      "HTTP://WWW.Example.COM/A",
      "http://example.com/a/./b/../c",
      "http://example.com/a/b/..",
      "http://example.com/a/%2e%2E/b",
      "http://example.com/..",
      "http://127.0.0.1/",
      "http://[::1]:8080/",
      "http://[2001:DB8::1]/",
      "http://[1:0:0:2:0:0:0:3]/",
      "http://255.255.255.255:65535/",
      "http://example.com:0/",
      "http://example.com:/",
      "http://example.com:80/",
      "https://example.com:443/",
      "ws://example.com:80/chat",
      "wss://example.com/chat",
      "ftp://example.com:21/pub",
      "http://example.com/s?" + (1..20).map { |i| "k#{i}=v#{i}" }.join("&"),
      "http://example.com/a%20b?x=%41#%zz",
      "http://example.com/a?b?c#d#e",
      "http://example.com/?",
      "http://example.com/#",
      "http://example.com/a;b=c,d:e@f[g]h|j~k!$&'()*+",
      "http://ex_ample-1.com/",
      "http://example.com/?a'b",
      "foo://host/path",
      "foo://Host/Path?q'r#f",
      "redis://user:pass@localhost:6379/0",
      "postgres://user@db.example.com:05432/app",
      "git://127.1/repo.git",
      "foo://h",
      "foo://h?q",
      "foo://[::1]/a/../b",
      "file:///etc/hosts",
      "file:///",
      "mailto:a@example.com",
      "mailto:a@example.com?subject=hi#x",
      "urn:isbn:0451450523",
      "javascript:alert(1)",
      "a+b-c.d:x",
      "http:/example.com/",
      "http:example.com/",
      "http:///example.com/",
      "http://xn--wgv71a119e.jp/",
      "http://XN--wgv71a119e.jp/",
      "http://a.xn--p1ai/",
      "http://0x7f.1/",
      "http://127.1/",
      "http://127.0.0.01/",
      "http://example.com./",
      "http://.example.com/",
      "http://a..b/",
      "http://ex%61mple.com/",
      "http://@example.com/",
      "http://:@example.com/",
      "http://:pass@example.com/",
      "file://localhost/etc",
      "file://host/share",
      "file:///C:/x",
      "file:///c|/x",
      "file:/etc",
      "foo:/path",
      "foo:///path",
      "foo:",
    ].each { |str| assert_quick(str) }
  end

  # --- the URLs left to the basic URL parser -------------------------

  def test_urls_left_to_basic_parser
    [
      "",
      "http:",
      "http://",
      "http://example.com\\a",
      "http:\\\\example.com/",
      " http://example.com/",
      "http://example.com/ ",
      "http://exa\tmple.com/",
      "http://exa\nmple.com/",
      "http://example.com/a b",
      "http://example.com/a\"b",
      "http://example.com/a<b>",
      "http://example.com/a`b",
      "http://example.com/a{b}",
      "http://example.com/#a`b",
      "http://\u{65E5}.jp/",
      "http://example.com/\u{65E5}",
      "http://256.0.0.1/",
      "http://1.2.3.4.5/",
      "http://example.1/",
      "http://example.0x1/",
      "http://example.com:65536/",
      "http://example.com:8a/",
      "http://a@b@example.com/",
      "http://us\"er@example.com/",
      "foo://h:65536/",
      "mailto:a b",
      "1a:b",
      "/relative",
      "//example.com/",
    ].each do |str|
      assert_nil(quick_split(str), str.dump)
    end
  end

  # --- agreement with the basic URL parser ---------------------------

  SCHEMES = %w[http HTTP https ws wss ftp file foo mailto].freeze
  USERINFOS = ["", "u@", "u:p@", "u:@", ":p@", "@", "U%41:p!$&'()*+,@", "u;=@", "a@b@"].freeze
  HOSTS = ["example.com", "EXAMPLE.com", "a", "a-b_c.d", "1.2.3.4", "01.2.3.4", "1.2.3", "a.1",
           "a.0x1", "a.0x", "a.09", "xn--a", "a.xn--", "a.", ".a", "a..b", "a%41", "", "0.0.0.0",
           "255.255.255.255", "256.1.1.1", "localhost", "LOCALHOST",
           "[::1]", "[::]", "[1::]", "[1:2:3:4:5:6:7:8]", "[1:0:0:2:0:0:0:3]", "[0:0:1:0:0:1:0:0]",
           "[1:0:0:1:0:0:0:0]", "[0:1:2:3:4:5:6:0]", "[ABCD::0001]", "[::ffff:1.2.3.4]", "[1:::2]",
           "[12345::]", "[1:2:3:4:5:6:7:8:9]", "[::1:2:3:4:5:6:7:8]", "[1::2:3:4:5:6:7:8]",
           "[1:2:3:4:5:6:7::]", "[1::2::3]", "[:1]", "[1:]", "[]", "[::1", "[g::]",
           "[1:2:3::4:5:6]", "[1:2:3:4::5:6:7]", "[1:2:3:4:5:6::]", "[::2:3:4:5:6:7]", "[1:0::2]",
           "[1::0:2]", "[0::1]", "[01::1]", "[1:2::3:0:0:0:4]", "[fe80::1]", "[2001:db8::]",
           "[:]", "[::::]", "[:::1]", "[1:::]", "[::1.2.3.4]", "[1::1.2.3.4]", "[::ffff:0.0.0.0]",
           "[1:2:3:4:5:6:1.2.3.4]", "[1:2:3:4:5:6:7:1.2.3.4]", "[::1.2.3]", "[::1.2.3.4.5]",
           "[::1.2.3.04]", "[::1.2.3.256]", "[1.2.3.4]", "[::1.2.3.4:5]", "[0x1::]",
           "[%31::]", "[v1.a]", "[a%25b]"].freeze
  PORTS = ["", ":", ":0", ":80", ":443", ":21", ":8080", ":65535", ":65536", ":00080", ":x"].freeze
  PATHS = ["", "/", "/a", "/a/b", "/a/./b", "/a/../b", "/..", "/.", "/a/..", "/%2e/", "/.%2E/a",
           "/a%2", "/a//b", "/A:b", "/C:", "/c|/x", "/a\\b", "/a b", "/;=@[]^|~", "/a'b"].freeze
  QUERIES = ["", "?", "?a=b", "?a?b", "?'", "?a b", "?%zz", "?a#"].freeze
  FRAGMENTS = ["", "#", "#f", "#a#b", "#`", "#a b", "#'"].freeze

  def test_agrees_with_basic_parser_for_authorities
    SCHEMES.each do |scheme|
      USERINFOS.each do |userinfo|
        HOSTS.each do |host|
          PORTS.each do |port|
            assert_same_as_basic_parser("#{scheme}://#{userinfo}#{host}#{port}/p")
          end
        end
      end
    end
  end

  # Every domain of up to five of these parts, which may be numbers of an
  # IPv4 address, and of a "." after them.
  IPV4_PARTS = [
    "", "0", "1", "00", "07", "08", "09", "010", "0377", "0400", "255", "256", "4294967295", "4294967296",
    "0x", "0X", "0x0", "0xff", "0XFF", "0x100", "0xffffffff", "0x100000000", "0x0000000001", "0xg",
    "00000000000000000001", "0" * 20, "1" * 12, "a", "0a", "x", "1x",
  ].freeze

  def test_agrees_with_basic_parser_for_ipv4_addresses
    (1..5).each do |n|
      parts = n <= 2 ? IPV4_PARTS : IPV4_PARTS.sample(9, random: Random.new(n))
      parts.repeated_permutation(n) do |labels|
        domain = labels.join(".")
        ["", "."].each do |dot|
          assert_same_as_basic_parser("http://#{domain}#{dot}/")
          assert_same_as_basic_parser("http://#{domain.upcase}#{dot}/")
        end
      end
    end
  end

  # Every host of up to four of these parts, which may be percent-encoded.
  PERCENT_HOST_PARTS = ["%", "%%", "%4", "%41", "%61", "%2E", "%2e", "%7F", "%7f", "%80", "%C3%A9", "%zz", "%g1", "%1g", "%20", "%25", "%2F", "%3A", "a", "B", "1", "."].freeze

  def test_agrees_with_basic_parser_for_percent_encoded_hosts
    (1..4).each do |n|
      parts = n <= 3 ? PERCENT_HOST_PARTS : PERCENT_HOST_PARTS.sample(11, random: Random.new(n))
      parts.repeated_permutation(n) do |labels|
        %w[http foo].each do |scheme|
          assert_same_as_basic_parser("#{scheme}://#{labels.join}/")
        end
      end
    end
    assert_quick("http://ex%61mple.com/")
    assert_quick("http://%65%78%61%6D%70%6C%65.com/")
    assert_equal("example.com", quick_split("http://%45X%61mple.com/")[2])
  end

  # Every userinfo of up to four of these parts.
  USERINFO_PARTS = [";", "=", ":", "a", "%3B", "%", "@"].freeze

  def test_agrees_with_basic_parser_for_userinfo_to_encode
    (1..4).each do |n|
      USERINFO_PARTS.repeated_permutation(n) do |parts|
        %w[http foo].each do |scheme|
          assert_same_as_basic_parser("#{scheme}://#{parts.join}@h/")
        end
      end
    end
    assert_equal("a%3Bb%3Dc", quick_split("http://a;b=c@h/")[1])
    assert_equal("%3B%3D:%3B%3D%3A%3B", quick_split("http://;=:;=:;@h/")[1])
  end

  def test_ipv4_addresses_are_read_quickly
    {
      "0x7f.1" => "127.0.0.1", "0X7F.0.0.1" => "127.0.0.1", "0177.1" => "127.0.0.1", "2130706433" => "127.0.0.1",
      "1.2.3" => "1.2.0.3", "1.2" => "1.0.0.2", "0x" => "0.0.0.0", "0x.0x.0x.0x." => "0.0.0.0",
      "0xffffffff" => "255.255.255.255", "255.0xffffff" => "255.255.255.255", "0377.0377.0377.0377" => "255.255.255.255",
      "0x0000000001.1" => "1.0.0.1", "00000000000000000001" => "0.0.0.1",
    }.each do |host, expected|
      str = "http://#{host}/"
      assert_quick(str)
      assert_equal(expected, quick_split(str)[2], str)
    end
  end

  # A "." is a part of an IPv4 address only, after the last ":".
  def test_ipv6_with_a_dot_before_its_ipv4_part_is_rejected
    ["[.::ffff:127.0.0.1]", "[.::1.2.3.4]", "[1.::1.2.3.4]", "[::.:1.2.3.4]", "[::1.:1.2.3.4]",
     "[1:2:3:4:5:.:1.2.3.4]", "[..::1.2.3.4]", "[.:1.2.3.4]"].each do |host|
      str = "http://#{host}/"
      assert_equal(:invalid, full_split(str), str)
      assert_same_as_basic_parser(str)
      assert_raise(URI::InvalidURIError, str) { P.parse(str) }
    end
  end

  # Every IPv6 address of up to four of these tokens.
  def test_agrees_with_basic_parser_for_ipv6_addresses
    tokens = ["", ":", "::", ".", "0", "1", "ffff", "FFFF", "12345", "g", "1.2.3.4", "127.0.0.1", "1.2.3", "256.0.0.1"]
    (1..4).each do |n|
      tokens.repeated_permutation(n) do |parts|
        assert_same_as_basic_parser("http://[#{parts.join}]/")
      end
    end
  end

  # IPv6 addresses written with every piece in four digits, and strings
  # of the same length that are not.
  FULL_IPV6_PIECES = ["0000", "0001", "000a", "00A0", "0a00", "a000", "ffff", "FFFF", "1234", "fFfF", "0010"].freeze

  def test_agrees_with_basic_parser_for_ipv6_addresses_in_full
    rng = Random.new(22634)
    addresses = [
      Array.new(8, "0000"), Array.new(8, "ffff"), Array.new(8, "FFFF"),
      %w[2001 0db8 0000 0000 0000 0000 0000 0001], %w[0000 0000 0001 0000 0000 0001 0000 0000],
      %w[0001 0000 0000 0002 0000 0000 0003 0004], %w[0000 0001 0002 0003 0004 0005 0006 0000],
      %w[0001 0000 0002 0003 0004 0005 0006 0007], %w[0000 0000 0000 0000 0000 ffff 7f00 0001],
    ]
    # Every piece zero or not, so every run of zeros.
    (0...256).each do |bits|
      addresses << (0...8).map { |i| bits[i] == 1 ? "0000" : FULL_IPV6_PIECES[1 + i % 10] }
    end
    2000.times { addresses << Array.new(8) { FULL_IPV6_PIECES.sample(random: rng) } }
    addresses.each do |pieces|
      assert_same_as_basic_parser("http://[#{pieces.join(":")}]/")
    end
    [
      "0000:0000:0000:0000:0000:0000:0000:000g", "0000:0000:0000:0000:0000:0000:0000:00001",
      "0000:0000:0000:0000:0000:0000:0000:000", "0000:0000:0000:0000:0000:0000:0000:0000:",
      ":0000:0000:0000:0000:0000:0000:0000:000", "0000:0000:0000:0000:0000:0000:0000.0000",
      "0000:0000:0000:0000:0000:0000:0000::000", "0000::0000:0000:0000:0000:0000:0000:000",
      "0000:0000:0000:0000:0000:0000:1.2.3.400", "00000:000:0000:0000:0000:0000:0000:0000",
      "0000:0000:0000:0000:0000:0000:0000:+000", "0000:0000:0000:0000:0000:0000:0000:0 00",
      "0000:0000:0000:0000:0000:0000:0000:0x00", "0000:0000:0000:0000:0000:0000:0000:\u{FF10}000",
    ].each do |ipv6|
      assert_same_as_basic_parser("http://[#{ipv6}]/")
    end
  end

  # IPv6 addresses of eight pieces, and with "::", in any case.
  EIGHT_IPV6_PIECES = ["0", "1", "a", "A", "10", "abc", "ABC", "ffff", "FFFF", "0001", "00a"].freeze

  def test_agrees_with_basic_parser_for_ipv6_addresses_of_eight_pieces
    rng = Random.new(306)
    addresses = []
    (0...256).each do |bits|
      ["1", "ffff", "A"].each do |piece|
        addresses << (0...8).map { |i| bits[i] == 1 ? "0" : piece }.join(":")
      end
    end
    3000.times { addresses << Array.new(8) { EIGHT_IPV6_PIECES.sample(random: rng) }.join(":") }
    1000.times do
      left = Array.new(rng.rand(0..6)) { EIGHT_IPV6_PIECES.sample(random: rng) }
      right = Array.new(rng.rand(0..(6 - left.size))) { EIGHT_IPV6_PIECES.sample(random: rng) }
      addresses << "#{left.join(":")}::#{right.join(":")}"
    end
    addresses.each do |ipv6|
      assert_same_as_basic_parser("http://[#{ipv6}]/")
    end
  end

  # An IPv6 address that is in its serialization, but for its case, is
  # read without splitting it.
  def test_serialized_ipv6_address_in_any_case_is_read_without_splitting_it
    parser = Class.new(URI::WHATWG_Parser) do
      private

      def quick_parse_ipv6(input)
        raise "split: #{input}"
      end
    end.new
    ["2001:db8:1:2:3:4:5:6", "1:0:2:0:3:0:4:0", "0:1:0:1:0:1:0:1", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
     "2001:DB8::1", "ABCD::", "::FFFF", "1:A:2:B:3:C:4:D", "FFFF:0:FFFF:0:FFFF:0:FFFF:0"].each do |ipv6|
      str = "http://[#{ipv6}]/"
      assert_equal(P.split(str), parser.split(str), str)
    end
  end

  # An IPv6 address with every piece in four digits is read without
  # splitting it.
  def test_ipv6_address_in_full_is_read_without_splitting_it
    parser = Class.new(URI::WHATWG_Parser) do
      private

      def quick_parse_ipv6(input)
        raise "split: #{input}"
      end
    end.new
    ["2001:0db8:0000:0000:0000:0000:0000:0001", "FFFF:0000:0000:0000:0000:0000:0000:0000",
     "0000:0000:0000:0000:0000:0000:0000:0000", "0001:0002:0003:0004:0005:0006:0007:0008"].each do |ipv6|
      str = "http://[#{ipv6}]/"
      assert_equal(P.split(str), parser.split(str), str)
    end
  end

  def test_agrees_with_basic_parser_for_paths_queries_and_fragments
    SCHEMES.each do |scheme|
      PATHS.each do |path|
        QUERIES.each do |query|
          FRAGMENTS.each do |fragment|
            assert_same_as_basic_parser("#{scheme}://h#{path}#{query}#{fragment}")
            assert_same_as_basic_parser("#{scheme}:#{path}#{query}#{fragment}")
            assert_same_as_basic_parser("#{scheme}:x#{path}#{query}#{fragment}")
          end
        end
      end
    end
  end

  # Every path of up to four segments from these, which covers the
  # removal of dot segments.
  SEGMENTS = ["a", ".", "..", "", "...", ".a", "a.", "%2e", "%2E.", ".%2e", "%2e%2e"].freeze

  def test_agrees_with_basic_parser_for_dot_segments
    (1..4).each do |size|
      SEGMENTS.repeated_permutation(size) do |segments|
        path = "/" + segments.join("/")
        ["http://h", "file://"].each do |prefix|
          str = "#{prefix}#{path}"
          assert_not_nil(quick_split(str), str.dump) unless path.include?("%")
          assert_same_as_basic_parser(str)
          assert_same_as_basic_parser("#{str}?q#f")
        end
      end
    end
  end

  # Long paths of dot segments, which the quick path reads. Each is
  # given the number of repetitions.
  LONG_DOT_PATHS = {
    "single dots after segments" => ->(n) { "http://h" + "/a/." * n },
    "double dots after segments" => ->(n) { "http://h" + "/a/b/.." * n },
    "single dots only" => ->(n) { "http://h" + "/." * n + "/a" },
    "double dots at the end" => ->(n) { "http://h" + "/a" * n + "/.." * n },
    "double dots above the root" => ->(n) { "http://h/" + "../" * n + "a" },
    "a file URL" => ->(n) { "file://" + "/a/." * n },
    "a non-special URL" => ->(n) { "foo://h" + "/a/b/.." * n },
  }.freeze

  def test_long_dot_paths_agree_with_basic_parser
    LONG_DOT_PATHS.each do |name, url|
      [0, 1, 2, 3, 1_000].each do |n|
        str = url[n]
        assert_not_nil(quick_split(str), "#{name} (#{n})")
        assert_same_as_basic_parser(str)
      end
    end
  end

  # A short path has its dot segments removed in place, and a longer one
  # segment by segment. Both must agree around the length between them.
  def test_dot_paths_around_the_length_of_a_short_path
    short = URI::WHATWG_Parser::QUICK_SHORT_PATH
    [short - 2, short - 1, short, short + 1, short + 2].each do |size|
      ["/a/.", "/a/b/..", "/.", "/..", "/a/./b/../"].each do |unit|
        path = (unit * (size / unit.size + 1))[0, size]
        [path, path.sub(/\/[^\/]*\z/, "/."), path.sub(/\/[^\/]*\z/, "/.."), path.sub(/\/[^\/]*\z/, "/a")].each do |p|
          next unless p.start_with?("/")
          assert_same_as_basic_parser("http://h#{p}")
          assert_same_as_basic_parser("foo://h#{p}")
        end
      end
    end
  end

  def test_long_dot_paths_in_linear_time
    LONG_DOT_PATHS.each do |name, url|
      assert_linear_performance([1_000, 10_000, 100_000], rehearsal: 100, pre: url) do |str|
        P.parse(str)
      end
    rescue Timeout::Error => e
      flunk("#{name}: #{e.message}")
    end
  end

  def test_join_of_a_long_dot_path_in_linear_time
    assert_linear_performance([1_000, 10_000, 100_000], rehearsal: 100, pre: ->(n) { "a/./" * n }) do |ref|
      P.join("http://h/x", ref)
    end
  end

  def test_agrees_with_basic_parser_for_every_ascii_character
    (0..0x7F).each do |c|
      ch = c.chr
      [
        "http://a#{ch}b/", "http://u#{ch}@h/", "http://h/#{ch}", "http://h/a#{ch}b",
        "http://h/?#{ch}", "http://h/##{ch}", "foo:#{ch}", "foo:a#{ch}b", "#{ch}http://h/",
        "http://h/#{ch}", "http#{ch}://h/", "file:///#{ch}",
      ].each { |str| assert_same_as_basic_parser(str) }
    end
  end

  # --- encodings -----------------------------------------------------

  def test_components_are_as_utf8_for_other_ascii_compatible_encodings
    expected = full_split("http://u:p@example.com:8080/a?q#f")
    [Encoding::US_ASCII, Encoding::BINARY, Encoding::ISO_8859_1].each do |encoding|
      str = "http://u:p@example.com:8080/a?q#f".encode(encoding)
      assert_equal(expected, full_split(str), encoding.name)
      components = quick_split(str)
      assert_not_nil(components, encoding.name)
      assert_equal(expected, components, encoding.name)
      assert_utf8_compatible(components, encoding.name)
    end
  end

  def test_encodings_that_are_not_ascii_compatible_are_left_to_basic_parser
    assert_nil(quick_split("http://example.com/".encode(Encoding::UTF_16LE)))
  end

  def test_invalid_byte_sequence_is_left_to_basic_parser
    assert_nil(quick_split("http://example.com/\xFF".b))
    assert_nil(quick_split("http://example.com/\xFF".dup.force_encoding(Encoding::UTF_8)))
  end

  # --- the public methods use it -------------------------------------

  def test_split_and_parse_agree
    ["http://U:p@EXAMPLE.com:80/a/../b?q#f", "mailto:a@example.com?s#f", "file:///a/./b"].each do |str|
      assert_equal(full_split(str), P.split(str), str)
      assert_equal(full_split(str), P.split(P.parse(str).to_s), str)
    end
  end
end

# URI::WHATWG_Parser#quick_resolve resolves a common reference against a
# URL. It must return the same components as the basic URL parser given
# the URL as the base, or nil to leave the reference to it.
class URI::TestWHATWGQuickResolve < Test::Unit::TestCase
  P = URI::WHATWG_PARSER

  def quick_resolve(base, reference)
    P.__send__(:quick_resolve, P.parse(base), reference)
  end

  def full_resolve(base, reference)
    P.__send__(:to_components, P.__send__(:basic_parse, reference, P.__send__(:url_record, P.parse(base))))
  rescue URI::InvalidURIError
    :invalid
  end

  def assert_same_as_basic_parser(base, reference)
    components = quick_resolve(base, reference)
    return if components.nil?
    assert_equal(full_resolve(base, reference), components, "#{reference.dump} against #{base}")
  end

  BASES = ["http://a/b/c/d;p?q", "https://u:p@h:8443/", "http://h", "ws://h/a/", "http://h/a?x#y",
           "http://h:80/a/b", "ftp://u@h/a/b/", "http://[::1]/a/b", "http://h/%2e/a",
           "file:///a/b", "foo://h/a", "mailto:x@h", "http://h/a/b?q#f"].freeze

  # RFC 3986, section 5.4, and more.
  REFERENCES = ["g", "./g", "g/", "/g", "//g", "?y", "g?y", "#s", "g#s", "g?y#s", ";x", "g;x",
                "g;x?y#s", "", ".", "./", "..", "../", "../g", "../..", "../../", "../../g",
                "../../../g", "../../../../g", "/./g", "/../g", "g.", ".g", "g..", "..g",
                "./../g", "./g/.", "g/./h", "g/../h", "g;x=1/./y", "g;x=1/../y", "g?y/./x",
                "g?y/../x", "g#s/./x", "g#s/../x", "http:g", "http:/g", "http://g/x", "https://g",
                "HTTP://G/", "foo:g", "mailto:a", "//g:80/x", "//u@g/", "/a//b", "a/%2e/b", "%2e%2e/g",
                "g\\h", "\\g", " g", "g h", "g\tx", "?y'", "#s`", "\u{65E5}", "?\u{65E5}", "g:h",
                "1g:h", "?", "#", "??", "##", "/", "//", "///g", "?y#", "g?#", "./g?y#s"].freeze

  def test_agrees_with_basic_parser
    BASES.each do |base|
      REFERENCES.each do |reference|
        assert_same_as_basic_parser(base, reference)
      end
    end
  end

  def test_common_references_are_resolved_quickly
    ["g", "./g", "../g", "/g", "?y", "#s", "", "g?y#s", "../../g", "http://g/x", "//g/x"].each do |reference|
      assert_not_nil(quick_resolve("http://a/b/c/d;p?q", reference), reference.dump)
    end
  end

  def test_references_left_to_basic_parser
    ["g\\h", " g", "g h", "\u{65E5}", "http:g", "http:/g"].each do |reference|
      assert_nil(quick_resolve("http://a/b/c/d;p?q", reference), reference.dump)
    end
    ["file:///a/b", "foo://h/a", "mailto:x@h"].each do |base|
      assert_nil(quick_resolve(base, "g"), base)
    end
  end

  def test_join_and_merge_agree
    base = "http://a/b/c/d;p?q"
    REFERENCES.each do |reference|
      expected = full_resolve(base, reference)
      if expected == :invalid
        assert_raise(URI::InvalidURIError, reference.dump) { P.join(base, reference) }
      else
        assert_equal(expected, P.split(P.join(base, reference).to_s), reference.dump)
        assert_equal(P.join(base, reference), P.parse(base).merge(reference), reference.dump)
      end
    end
  end
end

# Every absolute URI of RFC 3986, which URI::RFC3986_PARSER parses, is
# read by quick_split, unless its host is not ASCII once percent-decoded,
# which needs IDNA.
class URI::TestWHATWGQuickSplitRFC3986 < Test::Unit::TestCase
  P = URI::WHATWG_PARSER

  SCHEMES = %w[http HTTP https ws wss ftp file foo Foo+1.x mailto].freeze
  USERINFOS = [nil, "", "u", "u:p", ":p", "u:", ":", "u;x=1", "u:p:q", "%41b", "!$&'()*+,;=", "~._-", "U:P"].freeze
  HOSTS = ["h", "H", "a.b.", "a..b", ".", "", "%41b", "%7ex", "%2e", "a%2Eb", "a!b", "a$b", "a~b", "a_b",
           "a'b", "a(b)", "a*b", "a+b", "a,b", "a;b", "a=b", "a&b", "localhost", "LocalHost",
           "127.0.0.1", "0x7f.1", "127.1", "0177.0.0.1", "4294967295", "4294967296", "1.2.3.4.",
           "1.2.3.4.5", "999.1.1.1", "0x", "a.0x", "a.09", "09", "1.2.3.08", "xn--a", "XN--abc.de",
           "[::1]", "[::FFFF:1.2.3.4]", "[1:2:3:4:5:6:1.2.3.4]", "[::1.2.3.04]", "[v1.abc]",
           "[1::2:3:4:5:6:7:8]", "[2001:db8::]", "%00", "a%20b", "%5B"].freeze
  PORTS = [nil, "", "0", "80", "00080", "21", "443", "65535", "65536", "99999999999"].freeze
  PATHS = ["", "/", "/a", "/a/./b/../c", "/%2e%2E/a", "//a", "/C:/x", "/c:", "/a;p=1,2", "/a:b@c",
           "/!$&'()*+,;=~", "/..", "/a/.."].freeze
  QUERIES = [nil, "", "a=b", "a'b", "a/b?c", "%41"].freeze
  FRAGMENTS = [nil, "", "f", "a/b?c", "%41"].freeze
  PATHS_WITHOUT_AUTHORITY = ["", "/a", "/a/b", "/./a", "/a//b", "/a/..//b", "a", "a:b", "a/b", "%41", "a/../b",
                             "h/p", "/h/p", "///h/p", "C:/x", "/C:/x"].freeze

  def full_split(str)
    P.__send__(:to_components, P.__send__(:basic_parse, str))
  rescue URI::InvalidURIError
    :invalid
  end

  def rfc3986?(str)
    URI::RFC3986_PARSER.split(str)
    true
  rescue URI::InvalidURIError
    false
  end

  def needs_idna?(str)
    host = URI::RFC3986_PARSER.split(str)[2]
    return false if host.nil? || host.start_with?("[")
    decoded = P.__send__(:percent_decode, host)
    !(decoded.ascii_only? && decoded.valid_encoding?)
  end

  def check(str, failures)
    return unless rfc3986?(str)
    expected = full_split(str)
    components = P.__send__(:quick_split, str)
    if components.nil?
      failures << str unless expected == :invalid || needs_idna?(str)
    elsif components != expected
      failures << "#{str} => #{components.inspect}, expected #{expected.inspect}"
    end
  end

  def uris
    rng = Random.new(3986)
    Enumerator.new do |y|
      SCHEMES.each do |scheme|
        HOSTS.each do |host|
          USERINFOS.each do |userinfo|
            port = PORTS.sample(random: rng)
            y << "#{scheme}://#{userinfo ? "#{userinfo}@" : ""}#{host}#{port ? ":#{port}" : ""}/p"
          end
          PORTS.each { |port| y << "#{scheme}://#{host}#{port ? ":#{port}" : ""}" }
          PATHS.each do |path|
            query = QUERIES.sample(random: rng)
            fragment = FRAGMENTS.sample(random: rng)
            y << "#{scheme}://#{host}#{path}#{query ? "?#{query}" : ""}#{fragment ? "##{fragment}" : ""}"
          end
        end
        PATHS_WITHOUT_AUTHORITY.each do |path|
          QUERIES.each do |query|
            FRAGMENTS.each do |fragment|
              y << "#{scheme}:#{path}#{query ? "?#{query}" : ""}#{fragment ? "##{fragment}" : ""}"
            end
          end
        end
      end
    end
  end

  def test_reads_every_absolute_uri_of_rfc3986_as_the_basic_parser
    failures = []
    uris.each { |str| check(str, failures) }
    assert_equal([], failures.first(30), "#{failures.size} failures")
  end
end
