# frozen_string_literal: true
require 'test/unit'
require 'uri'

# The setters of a URL set a common value without the URL record, by
# the quick setters of URLMethods. They must change the URL as the setters of the
# URL Standard on the URL record do, or leave the value to them.
class URI::TestWHATWGQuickSet < Test::Unit::TestCase
  QUICK_SETTERS = %i[
    quick_set_scheme quick_set_user quick_set_password quick_set_userinfo quick_set_host
    quick_set_port quick_set_path quick_set_query quick_set_fragment
  ].freeze

  # Makes a URI set every value through the URL record.
  module SlowSetters
    QUICK_SETTERS.each do |name|
      define_method(name) { |*| false }
      private name
    end
  end

  # Records each component set through the URL record.
  module CountedSetters
    private

    def update_whatwg_url(component, value)
      URI::TestWHATWGQuickSet::SLOW_COMPONENTS << component
      super
    end
  end

  SLOW_COMPONENTS = []

  URLS = [
    "http://user:pass@example.com:8080/a/b?q#f",
    "http://example.com/",
    "http://example.com:80/a",
    "https://u@example.com/a",
    "https://:p@example.com/a",
    "http://[::1]/a",
    "http://1.2.3.4/",
    "ws://example.com/chat",
    "wss://example.com:444/chat",
    "ftp://u:p@ftp.example.com/pub/f;type=i",
    "ftp://ftp.example.com/",
    "file:///a/b",
    "file://host/a",
    "foo://user:pass@host:1/a?q#f",
    "foo://host",
    "foo://",
    "foo:/a/b",
    "foo:///a",
    "foo:opaque?q#f",
    "mailto:u@example.com",
  ].freeze

  VALUES = {
    port: [
      nil, "", 0, 1, 21, 80, 443, 8080, 65535, 65536, -1, 2**64,
      "0", "1", "80", "0080", "65535", "65536", "000000080", "99999",
      "8a", " 80", "\t80", "+80", "80\n", "-1", 1.5, :a,
      "\u{FF18}\u{FF10}", "80".encode("UTF-16LE"), "80".b,
    ],
    host: [
      "example.org", "EXAMPLE.org", "a", "a.", "1.2.3.4", "1.2.3.4.", "0x7f.1", "0x7F.1",
      "256.1.1.1", "4294967295", "4294967296", "1.2.3", "09", "0x", "1..2",
      "%41.com", "%41%42", "%00", "%20", "%2e", "%7f", "%zz", "%4", "%e3%81%82", "a%2eb",
      "xn--a", "xn--pokxncvks", "XN--pokxncvks", "a.xn--", "a_b", "a;b=c", "a!b",
      "a~b", "-a", "a'b", "a(b)", "a*b", "a+b", "a,b", "a$b", "a&b",
      "a:1", "a:", "a b", "", "[::1]", "[::1", "a/b", "a?b", "a#b", "a@b", "a\\b",
      "ex\tample", "a^b", "a|b", "a<b", "\u{4F8B}\u{3048}.jp", nil, 1, :a,
      "a".encode("UTF-16LE"), "a".b, "a" * 64, "#{"a" * 63}.b",
      "0X7F.1", "0x7F", "0XFF", "A.B.", "A_B", "a-", "_", "-", ".a", "..", "a..b",
      "a.1", "a.0x", "a.09", "example.cafe", "EXAMPLE.CAFE", "example.CAF", "EXAMPLE.COM.",
      "0.0.0.0", "255.255.255.255", "255.255.255.256", "1.2.3.04", "01.1.1.1", "1.2.3.4.5",
      "1.2.3.4".b, "1.2.3.4".encode("UTF-16LE"),
    ],
    hostname: [
      "example.org", "EXAMPLE.org", "::1", "[::1]", "1.2.3.4", "a:b", "", nil,
    ],
    path: [
      "/", "", "a", "/x/y", "/x/y/", "//x", "/./", "/.", "/..", "/a/./b", "/a/../b",
      "/a/.", "/a/..", "/.well-known", "/a.b", "/..a", "/a..", "/...",
      "/%2e", "/%2E", "/%2e%2E/x", "/.%2e", "/%2ea", "/a%2e", "/C:", "/C|",
      "/a%20b", "/a b", "/a%", "/a%zz", "/a%4", "/a\\b", "/a?b", "/a#b",
      "/a^b", "/a`b", "/a{b}", "/a|b", "/a'b", "/a\"b", "/a<b>", "/a;b=c:d@e",
      "/a;type=a", "/a;type=x", "/a!$&()*+,~-_b", "/\u{E9}", "/a\tb", "/a\nb",
      nil, 1, :a, "/x".encode("UTF-16LE"), "/x".b,
    ],
    query: [
      nil, "", "a=b", "a=b&c=d", "?a", "a?b", "a'b", "a#b", "a b", "a<b", "a>b",
      "a\"b", "a`b", "a^b{}|\\", "%41", "%", "%zz", "\u{E9}", "a\tb", "a\x7Fb",
      1, :a, "a".encode("UTF-16LE"), "a".b,
    ],
    fragment: [
      nil, "", "s", "a b", "a`b", "a#b", "a'b", "a?b", "%", "%41", "\u{E9}",
      "a<b", "a>b", "a\"b", "a{}|^\\", "a\nb", "a\x7Fb", 1, "a".encode("UTF-16LE"),
    ],
    scheme: [
      "http", "https", "HTTPS", "ws", "wss", "ftp", "file", "foo", "bar", "FOO",
      "http:x", "http:", "1a", "", "h t", nil, "ht\ttp", "\u{E9}", "a+b-c.d",
      "a".encode("UTF-16LE"), :http,
    ],
    user: [
      nil, "", "me", "m e", "a;b", "a=b", "a:b", "a@b", "a%41", "%", "a'b",
      "a!$&()*+,~-._b", "\u{E9}", "a/b", "a[b]", "a^b", "a|b", 1, "a".encode("UTF-16LE"),
    ],
    password: [
      nil, "", "pw", "p w", "a;b", "a=b", "a:b", "a@b", "a%41", "%", "a'b",
      "a!$&()*+,~-._b", "\u{E9}", "a/b", 1, "a".encode("UTF-16LE"),
    ],
    userinfo: [
      nil, "", "me", "me:", ":pw", ":", "me:pw", "me:pw:x", "a;b:c=d", "a@b:c",
      "%41:%42", "\u{E9}:x", "m e:p", ["me", "pw"], ["me", nil], [nil, "pw"], [],
      1, "me:pw".encode("UTF-16LE"),
    ],
  }.freeze

  VARIABLES = %i[@scheme @user @password @host @port @path @query @opaque @fragment @typecode].freeze

  def copy(value)
    case value
    when String then value.dup
    when Array then value.map { |v| copy(v) }
    else value
    end
  end

  # The URI of +url+, frozen if +frozen+, after its setter of
  # +component+ is given +value+, with what the setter returned or raised.
  def after_set(url, component, value, mod, frozen)
    uri = URI.parse(url)
    uri.extend(mod) if mod
    uri.freeze if frozen
    result =
      begin
        uri.public_send("#{component}=", value)
      rescue FrozenError => e
        # The message names the singleton class of +mod+ before Ruby 4.0.
        [e.class]
      rescue StandardError => e
        [e.class, e.message]
      end
    [
      result, uri.class, uri.to_s, uri.component.map { |c| uri.__send__(c) },
      uri.user, uri.password, uri.__send__(:whatwg_url?),
      VARIABLES.map { |v|
        next :undefined unless uri.instance_variable_defined?(v)
        variable = uri.instance_variable_get(v)
        variable.is_a?(String) ? [variable, variable.frozen?, variable.encoding] : variable
      },
    ]
  end

  def assert_same_as_url_record(url, component, value)
    [false, true].each do |frozen|
      message = "#{url.inspect}#{".freeze" if frozen}.#{component} = #{value.inspect}"
      expected = after_set(url, component, copy(value), SlowSetters, frozen)
      given = copy(value)
      actual = after_set(url, component, given, nil, frozen)
      assert_equal(expected, actual, message)

      strings = Array(given).select { |v| v.is_a?(String) }
      strings.each { |s| assert_not_predicate(s, :frozen?, "#{message} froze the value given") }
    end
  end

  VALUES.each do |component, values|
    define_method("test_#{component}_agrees_with_url_record") do
      URLS.each do |url|
        values.each { |value| assert_same_as_url_record(url, component, value) }
      end
    end
  end

  def test_value_changed_later_leaves_url
    uri = URI.parse("http://example.com/")
    %i[host path query fragment user password].each do |component|
      value = { host: +"example.org", path: +"/x", query: +"a", fragment: +"s", user: +"me", password: +"pw" }[component]
      uri.public_send("#{component}=", value)
      before = uri.to_s
      value << "z"
      assert_equal(before, uri.to_s, component.to_s)
    end
  end

  COMMON = [
    ["http://user:pass@example.com:8080/a/b?q#f", :port, 9090],
    ["http://user:pass@example.com:8080/a/b?q#f", :port, "9090"],
    ["http://user:pass@example.com:8080/a/b?q#f", :port, 80],
    ["http://user:pass@example.com:8080/a/b?q#f", :port, nil],
    ["http://user:pass@example.com:8080/a/b?q#f", :host, "example.org"],
    ["http://user:pass@example.com:8080/a/b?q#f", :host, "WWW.Example.org"],
    ["http://user:pass@example.com:8080/a/b?q#f", :host, "192.168.0.1"],
    ["http://user:pass@example.com:8080/a/b?q#f", :host, "a."],
    ["http://user:pass@example.com:8080/a/b?q#f", :host, "a_b-c.d"],
    ["http://user:pass@example.com:8080/a/b?q#f", :hostname, "example.org"],
    ["http://user:pass@example.com:8080/a/b?q#f", :path, "/x/y"],
    ["http://user:pass@example.com:8080/a/b?q#f", :path, "/.well-known/x"],
    ["http://user:pass@example.com:8080/a/b?q#f", :query, "a=b&c=d"],
    ["http://user:pass@example.com:8080/a/b?q#f", :query, nil],
    ["http://user:pass@example.com:8080/a/b?q#f", :fragment, "s"],
    ["http://user:pass@example.com:8080/a/b?q#f", :fragment, nil],
    ["http://user:pass@example.com:8080/a/b?q#f", :scheme, "https"],
    ["http://user:pass@example.com:8080/a/b?q#f", :user, "me"],
    ["http://user:pass@example.com:8080/a/b?q#f", :password, "pw"],
    ["http://user:pass@example.com:8080/a/b?q#f", :userinfo, "me:pw"],
    ["http://user:pass@example.com:8080/a/b?q#f", :userinfo, nil],
    ["http://user:pass@example.com:8080/a/b?q#f", :user, nil],
    ["http://user:pass@example.com:8080/a/b?q#f", :password, nil],
    ["foo://host/a", :port, nil],
    ["foo://user:pass@host:1/a?q#f", :host, "other"],
    ["foo://user:pass@host:1/a?q#f", :path, "/x/y"],
    ["foo://user:pass@host:1/a?q#f", :query, "a=b"],
    ["foo://user:pass@host:1/a?q#f", :port, 2],
    ["foo:opaque?q#f", :fragment, "g"],
  ].freeze

  def test_common_values_are_set_quickly
    COMMON.each do |url, component, value|
      SLOW_COMPONENTS.clear
      uri = URI.parse(url)
      uri.extend(CountedSetters)
      uri.public_send("#{component}=", copy(value))
      assert_equal([], SLOW_COMPONENTS, "#{url.inspect}.#{component} = #{value.inspect}")
    end
  end
end
