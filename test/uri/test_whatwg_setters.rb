# frozen_string_literal: false
require 'test/unit'
require 'uri'

# Setters of URIs built by URI::WHATWG_PARSER follow the setters of the
# URL Standard (https://url.spec.whatwg.org/#api): a value the URL
# Standard ignores leaves the URI silently unchanged. A value that is
# not a string of Unicode, and #opaque=, which the URL Standard has no
# setter for, raise URI::InvalidComponentError. Unlike the URL Standard,
# the credentials are cleared as URI::Generic clears them
# (CVE-2025-27221).
class URI::TestWHATWGSetters < Test::Unit::TestCase
  def url(str)
    URI::WHATWG_PARSER.parse(str)
  end

  def assert_set(expected, str, attribute, value)
    uri = url(str)
    uri.public_send("#{attribute}=", value)
    assert_equal(expected, uri.to_s, "#{str.dump}.#{attribute} = #{value.inspect}")
  end

  def assert_ignored(str, attribute, value)
    uri = url(str)
    assert_nothing_raised("#{str.dump}.#{attribute} = #{value.inspect}") do
      assert_same(value, uri.public_send("#{attribute}=", value))
    end
    assert_equal(url(str).to_s, uri.to_s, "unchanged after #{attribute} = #{value.inspect}")
  end

  def assert_rejected(str, attribute, value)
    uri = url(str)
    assert_raise(URI::InvalidComponentError, "#{str.dump}.#{attribute} = #{value.inspect}") do
      uri.public_send("#{attribute}=", value)
    end
    assert_equal(url(str).to_s, uri.to_s, "unchanged after #{attribute} = #{value.inspect}")
  end

  # --- which URIs ----------------------------------------------------

  def test_rfc3986_uris_keep_their_setters
    uri = URI::RFC3986_PARSER.parse("http://example.com/")
    assert_raise(URI::InvalidComponentError) { uri.host = "\u{65E5}\u{672C}\u{8A9E}.jp" }
    assert_raise(URI::InvalidComponentError) { uri.port = "8080abc" }
  end

  def test_uris_built_as_urls_take_the_setters
    uri = URI::File.build(path: "/file")
    assert_nothing_raised { uri.user = "foo" }
    assert_equal("file:///file", uri.to_s)
    uri = URI::HTTP.build(host: "example.com")
    uri.port = "8080abc"
    assert_equal("http://example.com:8080/", uri.to_s)
  end

  def test_rfc3986_uris_built_without_a_parser_keep_their_setters
    assert_raise(URI::InvalidComponentError) { URI::Generic.build(path: "/a").port = "abc" }
    assert_raise(URI::InvalidComponentError) { URI::LDAP.build(host: "h").port = "abc" }
  end

  def test_dup_keeps_the_setters
    uri = url("http://example.com/").dup
    uri.host = "\u{E9}"
    assert_equal("http://xn--9ca/", uri.to_s)
  end

  def test_marshal_keeps_the_setters
    uri = Marshal.load(Marshal.dump(url("http://example.com/")))
    uri.host = "\u{E9}"
    assert_equal("http://xn--9ca/", uri.to_s)
  end

  def test_merged_uri_keeps_the_setters
    uri = url("http://example.com/a") + "b"
    uri.host = "\u{E9}"
    assert_equal("http://xn--9ca/b", uri.to_s)
  end

  def test_merge_bang
    uri = url("http://example.com/a/b")
    uri.merge!("../c?q#f")
    assert_equal("http://example.com/c?q#f", uri.to_s)
  end

  def test_merge_bang_on_an_opaque_path
    uri = url("mailto:x")
    uri.merge!("#f")
    assert_equal("mailto:x#f", uri.to_s)
  end

  def test_merge_bang_on_a_non_special_uri
    uri = url("foo://h/a/b")
    uri.merge!("c")
    assert_equal("foo://h/a/c", uri.to_s)
  end

  # #scheme= keeps the class, while #merge returns a URI of the class of
  # the new scheme. #merge! still replaces the components.
  def test_merge_bang_after_the_scheme_changes
    [["https", "https://a/y", 443], ["ws", "ws://a/y", 80], ["wss", "wss://a/y", 443],
     ["ftp", "ftp://a/y", 21]].each do |scheme, expected, port|
      uri = url("http://a/x")
      uri.scheme = scheme
      assert_same(uri, uri.merge!("y"), scheme)
      assert_equal([URI::HTTP, scheme, expected, port], [uri.class, uri.scheme, uri.to_s, uri.port], scheme)
    end
  end

  def test_merge_bang_after_the_scheme_changes_keeps_another_port
    uri = url("http://a:8080/x")
    uri.scheme = "https"
    uri.merge!("y?q#f")
    assert_equal(["https://a:8080/y?q#f", 8080], [uri.to_s, uri.port])
  end

  def test_merge_bang_after_the_scheme_changes_with_an_absolute_url
    uri = url("http://a/x")
    uri.scheme = "https"
    uri.merge!("https://b/y")
    assert_equal("https://b/y", uri.to_s)
  end

  def test_merge_bang_after_the_scheme_changes_and_back
    uri = url("http://a/x")
    uri.scheme = "https"
    uri.scheme = "http"
    uri.merge!("y")
    assert_equal([URI::HTTP, "http://a/y", 80], [uri.class, uri.to_s, uri.port])
  end

  def test_merge_bang_after_the_scheme_changes_to_the_same
    uri = url("http://a/x")
    uri.scheme = "https"
    assert_nil(uri.merge!(""))
    assert_equal("https://a/x", uri.to_s)
  end

  def test_merged_uri_after_the_scheme_changes_equals_the_merged_bang
    uri = url("http://a/x")
    uri.scheme = "https"
    merged = uri.merge("y")
    uri.merge!("y")
    assert_equal(merged, uri)
  end

  # A URL of another scheme is rejected as with URI::RFC3986_PARSER,
  # and the URI stays unchanged.
  def test_merge_bang_with_a_url_of_another_scheme
    uri = url("http://a/x")
    assert_raise(ArgumentError) { uri.merge!("https://b/y") }
    assert_equal("http://a/x", uri.to_s)

    uri = url("http://a/x")
    uri.scheme = "https"
    assert_raise(ArgumentError) { uri.merge!("ws://b/y") }
    assert_equal("https://a/x", uri.to_s)
  end

  def test_the_value_is_returned
    uri = url("http://example.com/")
    assert_equal(8080, (uri.port = 8080))
  end

  # --- encodings of the values ---------------------------------------

  # A value is converted to UTF-8 before it is percent-encoded, as the
  # input of the parser is.
  def test_values_are_converted_to_utf8
    latin1 = "\u{E9}".encode("ISO-8859-1")
    assert_set("http://%C3%A9@example.com/", "http://example.com/", :user, latin1)
    assert_set("http://:%C3%A9@example.com/", "http://example.com/", :password, latin1)
    assert_set("http://xn--9ca/", "http://example.com/", :host, latin1)
    assert_set("http://example.com/%C3%A9", "http://example.com/", :path, latin1)
    assert_set("http://example.com/?%C3%A9", "http://example.com/", :query, latin1)
    assert_set("http://example.com/#%C3%A9", "http://example.com/", :fragment, latin1)
  end

  def test_userinfo_is_converted_to_utf8
    latin1 = "\u{E9}:\u{E9}".encode("ISO-8859-1")
    assert_set("http://%C3%A9:%C3%A9@example.com/", "http://example.com/", :userinfo, latin1)
    assert_set("http://%C3%A9:%C3%A9@example.com/", "http://example.com/", :userinfo,
               ["\u{E9}".encode("ISO-8859-1"), "\u{E9}".encode("ISO-8859-1")])
  end

  def test_ascii_incompatible_values
    assert_set("https://example.com/", "http://example.com/", :scheme, "https".encode("UTF-16LE"))
    assert_set("http://u@example.com/", "http://example.com/", :user, "u".encode("UTF-16LE"))
    assert_set("http://h/", "http://example.com/", :host, "h".encode("UTF-16BE"))
    assert_set("http://example.com:8080/", "http://example.com/", :port, "8080".encode("UTF-16LE"))
    assert_set("http://example.com/a%09b", "http://example.com/", :path, "a%09b".encode("UTF-16LE"))
    assert_set("http://example.com/?a%20%C3%A9", "http://example.com/", :query, "a \u{E9}".encode("UTF-16LE"))
    assert_set("http://example.com/#x", "http://example.com/", :fragment, "x".encode("UTF-32LE"))
  end

  def test_ascii_only_binary_values
    assert_set("http://example.com/?abc", "http://example.com/", :query, "abc".b)
  end

  def test_values_with_invalid_byte_sequences
    invalid = "\xFF".dup.force_encoding("UTF-8")
    %i[scheme user password userinfo host port path query fragment].each do |attribute|
      assert_rejected("http://example.com/", attribute, invalid)
    end
    assert_rejected("http://example.com/", :userinfo, ["u", invalid])
  end

  # A binary string has its bytes that are not ASCII percent-encoded, so
  # "\xE9" is "%E9", which is no host.
  def test_binary_values_that_are_not_utf8
    assert_set("http://example.com/?%E9", "http://example.com/", :query, "\xE9".b)
    assert_ignored("http://example.com/", :host, "\xE9".b)
  end

  def test_the_value_is_returned_as_given
    uri = url("http://example.com/")
    latin1 = "\u{E9}".encode("ISO-8859-1")
    assert_same(latin1, (uri.query = latin1))
  end

  # --- scheme= (protocol setter) -------------------------------------

  def test_scheme
    assert_set("https://example.com/", "http://example.com/", :scheme, "https")
    assert_set("https://example.com/", "http://example.com/", :scheme, "HTTPS")
    assert_set("wss://example.com/", "http://example.com/", :scheme, "wss")
    assert_set("bar://h/", "foo://h/", :scheme, "bar")
  end

  def test_scheme_up_to_a_colon
    assert_set("https://example.com/", "http://example.com/", :scheme, "https:foo")
  end

  def test_scheme_strips_tabs_and_newlines
    assert_set("https://example.com/", "http://example.com/", :scheme, "ht\ttp\ns")
  end

  def test_scheme_with_invalid_code_points
    assert_ignored("http://example.com/", :scheme, "")
    assert_ignored("http://example.com/", :scheme, "ht tp")
    assert_ignored("http://example.com/", :scheme, "1http")
    assert_ignored("http://example.com/", :scheme, "\u{E9}")
  end

  def test_scheme_between_special_and_not_special
    assert_ignored("http://example.com/", :scheme, "foo")
    assert_ignored("foo://example.com/", :scheme, "http")
  end

  def test_scheme_file_with_credentials_or_port
    assert_ignored("http://u@example.com/", :scheme, "file")
    assert_ignored("http://example.com:8080/", :scheme, "file")
    assert_set("file://example.com/", "http://example.com/", :scheme, "file")
  end

  def test_scheme_from_file_with_an_empty_host
    assert_ignored("file:///p", :scheme, "http")
    assert_set("http://h/p", "file://h/p", :scheme, "http")
  end

  def test_scheme_drops_the_new_default_port
    uri = url("http://example.com:443/")
    uri.scheme = "https"
    assert_equal("https://example.com/", uri.to_s)
    assert_equal(443, uri.port)
    assert_equal(443, uri.default_port)
  end

  def test_scheme_keeps_another_port
    assert_set("https://example.com:8080/", "http://example.com:8080/", :scheme, "https")
    # http://example.com/ has no port, not port 80.
    assert_set("https://example.com/", "http://example.com/", :scheme, "https")
  end

  # The class of an object cannot change, as for RFC 3986 URIs; parsing
  # the URI again gives the class of its new scheme.
  def test_scheme_keeps_the_class
    uri = url("http://example.com/")
    uri.scheme = "https"
    assert_instance_of(URI::HTTP, uri)
    assert_equal("https://example.com/", uri.to_s)
    assert_equal(443, uri.port)
    assert_instance_of(URI::HTTPS, URI::WHATWG_PARSER.parse(uri.to_s))

    uri = url("https://example.com/")
    uri.scheme = "http"
    assert_instance_of(URI::HTTPS, uri)
    assert_instance_of(URI::HTTP, URI::WHATWG_PARSER.parse(uri.to_s))

    uri = url("foo://example.com/")
    uri.scheme = "bar"
    assert_instance_of(URI::Generic, uri)
  end

  # --- user= and password= -------------------------------------------

  def test_user
    assert_set("http://me@example.com/", "http://example.com/", :user, "me")
    assert_set("http://me@example.com/", "http://u@example.com/", :user, "me")
  end

  # As URI::Generic#user=, unlike the username setter of the URL
  # Standard, user= clears the password.
  def test_user_clears_the_password
    assert_set("http://me@example.com/", "http://u:p@example.com/", :user, "me")
    assert_set("http://me@example.com/", "http://:p@example.com/", :user, "me")
    assert_set("http://u@example.com/", "http://u:p@example.com/", :user, "u")
    assert_set("foo://me@h/", "foo://u:p@h/", :user, "me")
  end

  def test_user_is_percent_encoded
    assert_set("http://a%20b%40c%3A@example.com/", "http://example.com/", :user, "a b@c:")
    assert_set("http://%C3%A9@example.com/", "http://example.com/", :user, "\u{E9}")
  end

  def test_user_keeps_tabs
    assert_set("http://a%09b@example.com/", "http://example.com/", :user, "a\tb")
  end

  def test_empty_user
    assert_set("http://example.com/", "http://u@example.com/", :user, "")
    assert_set("http://example.com/", "http://u:p@example.com/", :user, "")
    assert_set("http://example.com/", "http://u@example.com/", :user, nil)
    assert_set("http://example.com/", "http://u:p@example.com/", :user, nil)
    assert_set("http://example.com/", "http://:p@example.com/", :user, nil)
  end

  def test_password_keeps_the_user
    assert_set("http://u:q@example.com/", "http://u:p@example.com/", :password, "q")
    assert_set("http://u@example.com/", "http://u:p@example.com/", :password, nil)
  end

  def test_password
    assert_set("http://u:p@example.com/", "http://u@example.com/", :password, "p")
    assert_set("http://:p@example.com/", "http://example.com/", :password, "p")
    assert_set("http://u:a%20b%40%3A@example.com/", "http://u@example.com/", :password, "a b@:")
  end

  def test_empty_password
    assert_set("http://u@example.com/", "http://u:p@example.com/", :password, "")
    assert_set("http://example.com/", "http://:p@example.com/", :password, nil)
  end

  def test_credentials_without_a_host
    assert_ignored("file:///p", :user, "u")
    assert_ignored("file://h/p", :password, "p")
    assert_ignored("foo:///p", :user, "u")
    assert_ignored("foo:/p", :password, "p")
    assert_ignored("mailto:x", :user, "u")
  end

  # --- userinfo= (username and password setters) ---------------------

  def test_userinfo
    assert_set("http://u:p@example.com/", "http://example.com/", :userinfo, "u:p")
    assert_set("http://me:pw@example.com/", "http://u:p@example.com/", :userinfo, "me:pw")
  end

  def test_userinfo_without_a_colon_clears_the_password
    assert_set("http://u@example.com/", "http://x:y@example.com/", :userinfo, "u")
  end

  def test_userinfo_is_split_at_the_first_colon
    assert_set("http://u:a%3Ab@example.com/", "http://example.com/", :userinfo, "u:a:b")
    assert_set("http://:p@example.com/", "http://u@example.com/", :userinfo, ":p")
    assert_set("http://u@example.com/", "http://example.com/", :userinfo, "u:")
  end

  def test_userinfo_is_percent_encoded
    assert_set("http://a%20b%40c:d%20e@example.com/", "http://example.com/", :userinfo, "a b@c:d e")
    assert_set("http://%C3%A9:%C3%A9@example.com/", "http://example.com/", :userinfo, "\u{E9}:\u{E9}")
  end

  def test_userinfo_keeps_tabs
    assert_set("http://a%09b:c%0Ad@example.com/", "http://example.com/", :userinfo, "a\tb:c\nd")
  end

  def test_userinfo_as_an_array
    assert_set("http://u:a%3Ab@example.com/", "http://example.com/", :userinfo, ["u", "a:b"])
    assert_set("http://u@example.com/", "http://x:y@example.com/", :userinfo, ["u"])
    assert_set("http://u@example.com/", "http://x:y@example.com/", :userinfo, ["u", nil])
  end

  def test_empty_userinfo_clears_the_credentials
    assert_set("http://example.com/", "http://u:p@example.com/", :userinfo, "")
    assert_set("http://example.com/", "http://u:p@example.com/", :userinfo, ":")
    assert_set("http://example.com/", "http://u:p@example.com/", :userinfo, nil)
  end

  def test_userinfo_without_a_host
    assert_ignored("file:///p", :userinfo, "u:p")
    assert_ignored("file://h/p", :userinfo, "u:p")
    assert_ignored("foo:///p", :userinfo, "u:p")
    assert_ignored("foo:/p", :userinfo, "u:p")
    assert_ignored("mailto:x", :userinfo, "u:p")
    assert_ignored("foo:///p", :userinfo, nil)
  end

  def test_userinfo_value_is_returned
    uri = url("http://example.com/")
    assert_equal("u:p", (uri.userinfo = "u:p"))
  end

  def test_userinfo_keeps_the_uri_reparsable
    uri = url("foo://h/x")
    uri.userinfo = "a b"
    uri.path = "y"
    assert_equal("foo://a%20b@h/y", uri.to_s)
  end

  # --- opaque= -------------------------------------------------------

  # The URL Standard has no setter for an opaque path, which only the
  # href setter changes. opaque= of a URL with an opaque path parses the
  # scheme, ":", the value and the fragment as the href setter does. As
  # #opaque, the value includes the query.

  def test_opaque
    assert_set("mailto:y", "mailto:x", :opaque, "y")
    assert_set("urn:c:d", "urn:a:b", :opaque, "c:d")
    assert_set("urn:c:d#f", "urn:a:b?q#f", :opaque, "c:d")
    assert_set("urn:c:d?x#f", "urn:a:b?q#f", :opaque, "c:d?x")
    assert_set("urn:c?#f", "urn:a#f", :opaque, "c?")
  end

  def test_empty_opaque
    assert_set("urn:", "urn:a:b", :opaque, "")
    assert_set("urn:", "urn:a:b", :opaque, nil)
    assert_set("urn:#f", "urn:a?q#f", :opaque, "")
  end

  def test_opaque_is_parsed_as_by_the_href_setter
    assert_set("urn:c d", "urn:a", :opaque, "c d")
    assert_set("urn: a", "urn:a", :opaque, " a")
    assert_set("urn:a", "urn:b", :opaque, "a ")
    assert_set("urn:ab", "urn:a", :opaque, "a\tb")
    assert_set("urn:ab", "urn:a", :opaque, "a\nb")
    assert_set("urn:%C3%A9", "urn:a", :opaque, "\u{E9}")
    assert_set("urn:a%01b", "urn:a", :opaque, "a\x01b")
    assert_set("urn:a%zz", "urn:a", :opaque, "a%zz")
    assert_set("urn:a b?c%20d", "urn:a", :opaque, "a b?c d")
    # As "urn:a #f" is parsed, before a fragment.
    assert_set(url("urn:a #f").to_s, "urn:x#f", :opaque, "a ")
  end

  def test_opaque_of_its_getter_leaves_the_url_unchanged
    ["urn:a:b", "urn:a:b?q", "urn:a:b?q#f", "urn:a?", "urn:", "mailto:a@b", "javascript:alert(1)", "urn:%C3%A9%20x"].each do |str|
      uri = url(str)
      uri.opaque = uri.opaque
      assert_equal(url(str).to_s, uri.to_s, str)
    end
  end

  def test_opaque_keeps_the_class_and_the_scheme
    uri = url("mailto:x")
    uri.opaque = "y"
    assert_equal(["mailto", url("mailto:x").class, "y"], [uri.scheme, uri.class, uri.opaque])
  end

  # A value with "#" changes the fragment, and one that starts with "/"
  # gives a path that is not opaque.
  def test_opaque_that_changes_another_component_is_rejected
    assert_rejected("urn:a", :opaque, "b#c")
    assert_rejected("urn:a#f", :opaque, "#")
    assert_rejected("urn:a", :opaque, "/b")
    assert_rejected("urn:a", :opaque, "//h/b")
  end

  # A URL without an opaque path cannot get one, as with URI::Generic,
  # whose opaque= rejects a URI with a host or a path.
  def test_opaque_of_a_url_without_an_opaque_path_is_rejected
    assert_rejected("http://example.com/", :opaque, "zz")
    assert_rejected("http://example.com/", :opaque, nil)
    assert_rejected("http://example.com/", :opaque, "")
    assert_rejected("foo:///x", :opaque, "zz")
    assert_rejected("foo://h", :opaque, "zz")
    assert_rejected("foo:/x", :opaque, "zz")
    assert_rejected("file:///x", :opaque, "zz")
  end

  # --- host= (hostname setter) ---------------------------------------

  def test_host
    assert_set("http://example.org/p", "http://example.com/p", :host, "example.org")
    assert_set("http://example.org/p", "http://example.com/p", :host, "EXAMPLE.org")
    assert_set("http://127.0.0.1/", "http://example.com/", :host, "0x7f.1")
    assert_set("http://[::1]/", "http://example.com/", :host, "[0:0::1]")
  end

  def test_host_to_ascii
    assert_set("http://xn--wgv71a119e.jp/", "http://example.com/", :host, "\u{65E5}\u{672C}\u{8A9E}.jp")
  end

  def test_host_keeps_the_port
    assert_set("http://example.org:8080/", "http://example.com:8080/", :host, "example.org")
  end

  def test_host_with_a_port
    assert_ignored("http://example.com/", :host, "example.org:8080")
  end

  # A ":" inside brackets is part of an IPv6 address, and one outside
  # them starts the port, which the hostname setter does not set.
  def test_host_with_colons_and_brackets
    assert_set("http://[::1]/", "http://example.com/", :host, "[::1]")
    assert_set("http://[::1]/", "http://example.com/", :host, "[::1]/x")
    assert_set("http://[::1]/", "http://example.com/", :host, "[::1]?x")
    assert_ignored("http://example.com/", :host, "[::1]:8080")
    assert_ignored("http://example.com/", :host, ":")
    assert_ignored("http://example.com/", :host, ":8080")
    assert_ignored("http://example.com/", :host, "a:")
    assert_ignored("http://example.com/", :host, "a]:b")
    assert_ignored("http://example.com/", :host, "[a]b:c")
    assert_ignored("http://example.com/", :host, "[::1/]")
    assert_ignored("foo://example.com/", :host, "[::1]:1")
    assert_set("foo://[::1]/", "foo://example.com/", :host, "[::1]")
  end

  def test_host_up_to_a_path_query_or_fragment
    assert_set("http://a/p", "http://example.com/p", :host, "a/b")
    assert_set("http://a/p", "http://example.com/p", :host, "a?b")
    assert_set("http://a/p", "http://example.com/p", :host, "a#b")
    assert_set("http://a/p", "http://example.com/p", :host, "a\\b")
  end

  def test_host_strips_tabs_and_newlines
    assert_set("http://example.org/", "http://example.com/", :host, "exa\tmple.o\nrg")
  end

  def test_invalid_host
    assert_ignored("http://example.com/", :host, "a b")
    assert_ignored("http://example.com/", :host, "a%")
    assert_ignored("http://example.com/", :host, "[::1")
    assert_ignored("http://example.com/", :host, "a\u{200C}b")
  end

  def test_empty_host_of_a_special_uri
    assert_ignored("http://example.com/", :host, "")
    assert_ignored("http://example.com/", :host, nil)
    assert_ignored("http://example.com/", :host, "/a")
  end

  def test_host_of_a_non_special_uri
    assert_set("foo://example.org/p", "foo://example.com/p", :host, "example.org")
    assert_set("foo://%C3%A9/p", "foo://example.com/p", :host, "\u{E9}")
    assert_ignored("foo://example.com/p", :host, "a\\b")
  end

  def test_empty_host_of_a_non_special_uri
    assert_set("foo:///p", "foo://example.com/p", :host, "")
    assert_ignored("foo://u@example.com/p", :host, "")
    assert_ignored("foo://example.com:8080/p", :host, "")
  end

  def test_host_of_an_opaque_path
    assert_ignored("mailto:x", :host, "example.com")
  end

  def test_host_of_a_file_uri
    assert_set("file://example.com/p", "file:///p", :host, "example.com")
    assert_set("file:///p", "file://example.com/p", :host, "localhost")
    assert_set("file:///p", "file://example.com/p", :host, "")
    assert_ignored("file:///p", :host, "example.com:8080")
  end

  def test_host_of_a_file_uri_is_parsed_as_a_special_host
    assert_set("file:///p", "file://example.com/p", :host, "LOCALHOST")
    assert_set("file:///p", "file://example.com/p", :host, "loc%41lhost")
    assert_set("file://xn--9ca/p", "file:///p", :host, "\u{E9}")
    assert_set("file://127.0.0.1/p", "file:///p", :host, "0x7f.1")
    assert_set("file://[::1]/p", "file:///p", :host, "[::1]")
    assert_ignored("file:///p", :host, "a b")
    assert_ignored("file:///p", :host, "C:")
    assert_ignored("file:///p", :host, "[::1")
  end

  def test_host_of_a_file_uri_up_to_a_path_query_or_fragment
    assert_set("file://a/p", "file:///p", :host, "a/b")
    assert_set("file://a/p", "file:///p", :host, "a\\b")
    assert_set("file://a/p", "file:///p", :host, "a?b")
    assert_set("file://a/p", "file:///p", :host, "a#b")
    assert_set("file:///p", "file://example.com/p", :host, "/a")
  end

  def test_hostname_wraps_ipv6
    uri = url("http://example.com/")
    uri.hostname = "::1"
    assert_equal("http://[::1]/", uri.to_s)
  end

  # --- port= ---------------------------------------------------------

  def test_port
    assert_set("http://example.com:8080/", "http://example.com/", :port, 8080)
    assert_set("http://example.com:8080/", "http://example.com/", :port, "8080")
    assert_set("http://example.com:0/", "http://example.com/", :port, 0)
  end

  def test_port_boundaries
    assert_set("http://example.com:65535/", "http://example.com/", :port, 65535)
    assert_ignored("http://example.com/", :port, 65536)
    assert_ignored("http://example.com/", :port, "99999999999999999999")
  end

  def test_port_with_leading_zeros
    assert_set("http://example.com:65535/", "http://example.com/", :port, "0" * 100 + "65535")
    assert_ignored("http://example.com/", :port, "0" * 100 + "65536")
    assert_set("http://example.com:0/", "http://example.com/", :port, "0" * 100)
    assert_set("http://example.com/", "http://example.com:8080/", :port, "0" * 100 + "80")
    assert_set("http://example.com:8080/", "http://example.com/", :port, "0" * 100 + "8080abc")
  end

  def test_port_with_many_digits
    assert_ignored("http://example.com/", :port, "1" + "0" * 5)
    assert_ignored("http://example.com/", :port, "1" * 100)
    assert_ignored("http://example.com/", :port, "1" * 100 + "abc")
  end

  def test_port_in_linear_time
    pre = ->(n) { [url("http://example.com/"), "1" * n] }
    assert_linear_performance([10_000, 100_000, 1_000_000], pre: pre) do |uri, digits|
      uri.port = digits
    rescue URI::InvalidComponentError
    end
  end

  def test_port_up_to_a_non_digit
    assert_set("http://example.com:8080/", "http://example.com/", :port, "8080abc")
    assert_set("http://example.com:8080/", "http://example.com/", :port, "8080/x")
  end

  def test_port_strips_tabs_and_newlines
    assert_set("http://example.com:8080/", "http://example.com/", :port, "80\t8\n0")
  end

  def test_port_without_digits
    assert_ignored("http://example.com/", :port, "abc")
    assert_ignored("http://example.com/", :port, " 8080")
    assert_ignored("http://example.com/", :port, -1)
  end

  def test_default_port
    uri = url("http://example.com:8080/")
    uri.port = 80
    assert_equal("http://example.com/", uri.to_s)
    assert_equal(80, uri.port)
  end

  # The port of a URL without one is the default port of its scheme
  # from the start, and a setter of another component keeps it.
  def test_default_port_is_kept_by_another_setter
    [["http://h/a", 80], ["https://h/a", 443], ["ws://h/a", 80], ["wss://h/a", 443],
     ["ftp://h/a", 21], ["ftp://h:21/a", 21], ["ftp://h:2121/a", 2121],
     ["FTP://h/a", 21], ["file:///a", nil], ["foo://h/a", nil]].each do |str, port|
      uri = url(str)
      assert_equal(port, uri.port, str)
      uri.query = "q"
      assert_equal(port, uri.port, "#{str} after query=")
      uri.fragment = "f"
      assert_equal(port, uri.port, "#{str} after fragment=")
    end
  end

  def test_default_port_of_a_joined_ftp_url
    assert_equal(21, URI::WHATWG_PARSER.join("ftp://h/a", "b").port)
    assert_equal(21, (url("ftp://h/a") + "b").port)
  end

  def test_empty_port
    assert_set("http://example.com/", "http://example.com:8080/", :port, "")
    assert_set("http://example.com/", "http://example.com:8080/", :port, nil)
    assert_set("foo://example.com/", "foo://example.com:8080/", :port, nil)
  end

  def test_port_of_only_tabs_and_newlines
    # Only the empty string removes the port; tabs and newlines are
    # removed afterwards and leave no digits.
    assert_ignored("http://example.com:8080/", :port, "\n\t")
  end

  def test_port_without_a_host
    assert_ignored("file://example.com/", :port, 8080)
    assert_ignored("foo:///p", :port, 8080)
    assert_ignored("foo:/p", :port, 8080)
  end

  # --- clearing the credentials --------------------------------------
  #
  # As URI::Generic does since CVE-2025-27221, host=, hostname= and port=
  # clear the credentials, unlike the setters of the URL Standard, so
  # that they are not sent to another host or port.

  def test_host_clears_the_credentials
    assert_set("http://example.org/", "http://u:p@example.com/", :host, "example.org")
    assert_set("http://example.org/", "http://u@example.com/", :host, "example.org")
    assert_set("http://example.org/", "http://:p@example.com/", :host, "example.org")
    assert_set("http://example.org:8080/", "http://u:p@example.com:8080/", :host, "example.org")
    assert_set("http://[::1]/", "http://u:p@example.com/", :host, "[::1]")
    assert_set("foo://h2/p", "foo://u:p@h/p", :host, "h2")
  end

  def test_host_of_the_same_value_clears_the_credentials
    assert_set("http://example.com/", "http://u:p@example.com/", :host, "example.com")
    assert_set("http://example.com/", "http://u:p@example.com/", :host, "EXAMPLE.com")
  end

  def test_hostname_clears_the_credentials
    assert_set("http://example.org/", "http://u:p@example.com/", :hostname, "example.org")
    assert_set("http://[::1]/", "http://u:p@example.com/", :hostname, "::1")
  end

  def test_port_clears_the_credentials
    assert_set("http://example.com:8080/", "http://u:p@example.com/", :port, 8080)
    assert_set("http://example.com:8080/", "http://u@example.com:81/", :port, "8080")
    assert_set("http://example.com/", "http://u:p@example.com:8080/", :port, "")
    assert_set("http://example.com/", "http://u:p@example.com:8080/", :port, nil)
    assert_set("http://example.com/", "http://u:p@example.com/", :port, 80)
    assert_set("http://example.com:65535/", "http://u:p@example.com/", :port, 65535)
    assert_set("foo://h:1/", "foo://u:p@h/", :port, 1)
  end

  def test_ignored_host_or_port_keeps_the_credentials
    assert_ignored("http://u:p@example.com/", :host, "exa mple.org")
    assert_ignored("http://u:p@example.com/", :host, "")
    assert_ignored("http://u:p@example.com/", :host, "example.org:8080")
    assert_ignored("http://u:p@example.com/", :port, 65536)
    assert_ignored("http://u:p@example.com/", :port, "x")
    assert_ignored("sc://u@h/", :host, "")
  end

  def test_other_setters_keep_the_credentials
    assert_set("http://u:p@example.com/x", "http://u:p@example.com/", :path, "/x")
    assert_set("http://u:p@example.com/?q", "http://u:p@example.com/", :query, "q")
    assert_set("http://u:p@example.com/#f", "http://u:p@example.com/", :fragment, "f")
    assert_set("https://u:p@example.com/", "http://u:p@example.com/", :scheme, "https")
  end

  def test_host_without_credentials_is_unchanged
    assert_set("http://example.org/", "http://example.com/", :host, "example.org")
    assert_set("file://h2/p", "file://h/p", :host, "h2")
  end

  def test_merge_with_another_authority_drops_the_credentials
    base = url("http://u:p@example.com/a")
    assert_equal("http://example.org/", (base + "//example.org/").to_s)
    assert_equal("http://example.org/", base.merge("http://example.org/").to_s)
    assert_equal("http://u:p@example.com/b", (base + "b").to_s)
  end

  # --- path= (pathname setter) ---------------------------------------

  def test_path
    assert_set("http://example.com/a/b", "http://example.com/x", :path, "/a/b")
    assert_set("http://example.com/a", "http://example.com/x", :path, "a")
    assert_set("http://example.com/", "http://example.com/x", :path, "")
  end

  def test_path_is_normalized_and_percent_encoded
    assert_set("http://example.com/b", "http://example.com/x", :path, "/a/../b")
    assert_set("http://example.com/a%20b", "http://example.com/x", :path, "a b")
    assert_set("http://example.com/a%3Fb%23c", "http://example.com/x", :path, "a?b#c")
  end

  def test_path_keeps_query_and_fragment
    assert_set("http://example.com/a?q#f", "http://example.com/x?q#f", :path, "a")
  end

  def test_path_backslashes
    assert_set("http://example.com/a/b", "http://example.com/x", :path, "\\a\\b")
    assert_set("foo://h/\\a", "foo://h/x", :path, "\\a")
  end

  def test_path_of_a_non_special_uri
    assert_set("foo://h/a", "foo://h/x", :path, "a")
    assert_set("foo://h", "foo://h/x", :path, "")
    assert_set("foo:/", "foo:/x", :path, "")
    assert_set("foo:/.//a", "foo:/x", :path, "//a")
  end

  def test_path_of_a_file_uri
    assert_set("file:///C:/a", "file:///x", :path, "C|/a")
  end

  def test_path_of_an_opaque_path
    assert_ignored("mailto:x", :path, "y")
  end

  # --- query= (search setter) ----------------------------------------

  def test_query
    assert_set("http://example.com/?a=b", "http://example.com/", :query, "a=b")
    assert_set("http://example.com/?a%20b", "http://example.com/?x", :query, "a b")
    assert_set("http://example.com/?", "http://example.com/?x", :query, "")
  end

  def test_query_keeps_a_leading_question_mark
    assert_set("http://example.com/??a", "http://example.com/", :query, "?a")
  end

  def test_query_percent_encoding
    assert_set("http://example.com/?%27%23", "http://example.com/", :query, "'#")
    assert_set("foo://h/?'%23", "foo://h/", :query, "'#")
    assert_set("http://example.com/?%C3%A9", "http://example.com/", :query, "\u{E9}")
  end

  def test_query_strips_tabs_and_newlines
    assert_set("http://example.com/?ab", "http://example.com/", :query, "a\tb\n")
  end

  def test_query_removed
    assert_set("http://example.com/#f", "http://example.com/?q#f", :query, nil)
  end

  def test_query_of_an_opaque_path
    assert_set("mailto:x?a", "mailto:x", :query, "a")
    assert_set("mailto:x", "mailto:x?q", :query, nil)
  end

  def test_query_removed_from_an_opaque_path_ending_with_a_space
    # The space before "?" was encoded when parsed, so it stays.
    assert_set("sc:a%20", "sc:a ?q", :query, nil)
  end

  # --- fragment= (hash setter) ---------------------------------------

  def test_fragment
    assert_set("http://example.com/#a", "http://example.com/", :fragment, "a")
    assert_set("http://example.com/#a%20b%60", "http://example.com/#x", :fragment, "a b`")
    assert_set("http://example.com/#a#b", "http://example.com/", :fragment, "a#b")
    assert_set("http://example.com/#", "http://example.com/#x", :fragment, "")
  end

  def test_fragment_strips_tabs_and_newlines
    assert_set("http://example.com/#ab", "http://example.com/", :fragment, "a\tb\n")
  end

  def test_fragment_removed
    assert_set("http://example.com/?q", "http://example.com/?q#f", :fragment, nil)
  end

  def test_fragment_removed_from_an_opaque_path_ending_with_a_space
    assert_set("sc:a%20", "sc:a #f", :fragment, nil)
  end
  # --- the URL record behind a URI -----------------------------------

  # A setter applies to the URL record that the URI serializes, so
  # every other part is kept as it is.
  URLS_KEPT_BY_SETTERS = [
    "http://example.com/",
    "http://u:p@example.com:8080/a/b?q#f",
    "http://u@example.com/",
    "http://:p@example.com/",
    "http://example.com/?#",
    "http://example.com/a/",
    "http://example.com//a//b",
    "http://192.168.0.1/",
    "http://[::1]:8080/",
    "http://xn--9ca/",
    "https://example.com:443/",
    "ws://example.com:80/",
    "file:///",
    "file:///C:/a",
    "file://host/a",
    "foo://",
    "foo:///",
    "foo://h",
    "foo://h/",
    "foo://H/%C3%A9",
    "foo://h:1/a",
    "foo:",
    "foo:/",
    "foo:/a/b",
    "foo:/.//a/b",
    "foo:/..//a",
    "foo:/a/..//b",
    "mailto:x",
    "mailto:x?q",
    "mailto:x?",
    "sc:a%20",
    "sc:a%20?q",
    "sc:",
    "sc:?q",
  ].freeze

  def test_setters_keep_the_other_parts
    URLS_KEPT_BY_SETTERS.each do |str|
      expected = url(str).to_s
      uri = url(str)
      uri.fragment = "f2"
      assert_equal(expected.sub(/#.*\z/, "") + "#f2", uri.to_s, str)
      uri.fragment = nil
      assert_equal(expected.sub(/#.*\z/, ""), uri.to_s, str)
    end
  end

  def test_setters_keep_the_components
    URLS_KEPT_BY_SETTERS.each do |str|
      uri = url(str)
      uri.fragment = uri.fragment
      fresh = url(str)
      %i[scheme user password host port path opaque query fragment].each do |component|
        assert_equal(fresh.public_send(component), uri.public_send(component), "#{str}: #{component}")
      end
    end
  end

  def test_setters_apply_to_the_hostless_path_written_with_a_dot
    assert_set("foo:/.//a/c", "foo:/.//a/b", :path, "//a/c")
    assert_set("foo:/.//a/b?q", "foo:/.//a/b", :query, "q")
    assert_set("foo:/a", "foo:/.//a/b", :path, "a")
  end

  def test_setters_apply_to_an_opaque_path_with_a_query
    assert_set("mailto:x?r", "mailto:x?q", :query, "r")
    assert_set("mailto:x", "mailto:x?q", :query, nil)
    assert_set("mailto:x?q#f", "mailto:x?q", :fragment, "f")
  end

  def test_setters_after_normalize
    uri = url("foo://H/")
    uri.normalize!
    uri.fragment = "f"
    assert_equal("foo://H/#f", uri.to_s)
  end

  # --- frozen components ---------------------------------------------

  # A URL changes only through its setters, as in the URL Standard,
  # whose getters return strings that cannot be changed. So the
  # components of a URL are frozen: changing one in place would skip
  # the setter and its percent-encoding and validation.
  STRING_COMPONENTS = %i[scheme user password host path opaque query fragment].freeze

  def assert_frozen_components(uri, message = uri.to_s)
    STRING_COMPONENTS.each do |component|
      value = uri.public_send(component)
      next if value.nil?
      assert_predicate(value, :frozen?, "#{message}: #{component}")
    end
  end

  FROZEN_COMPONENT_URLS = (URLS_KEPT_BY_SETTERS + [
    "http://a",
    "http://a?q",
    "http://a#f",
    "http://a?#",
    "file://h",
    "file:",
    "HTTP://U:P@EXAMPLE.COM:80/a/../b c?d e#f g",
    "http://0x7f.1/",
    "http://ex%61mple.com/",
    "http://\u65e5\u672c\u8a9e.jp/",
    "http://[2001:db8::1]/",
    "http://[::ffff:127.0.0.1]/",
    "urn:a:b?q#f",
    "data:text/plain,a b",
    "blob:https://example.com/a",
    "javascript:alert(1)",
  ]).freeze

  def test_components_of_a_parsed_url_are_frozen
    FROZEN_COMPONENT_URLS.each do |str|
      assert_frozen_components(url(str), str)
    end
  end

  def test_components_cannot_be_changed_in_place
    uri = url("http://u:p@example.com/a?q#f")
    %i[user password host path query fragment].each do |component|
      assert_raise(FrozenError, component.to_s) { uri.public_send(component) << "x" }
    end
    assert_raise(FrozenError) { uri.host.replace("ex ample") }
    assert_equal("http://u:p@example.com/a?q#f", uri.to_s)
  end

  def test_empty_paths_are_frozen_but_not_shared
    a = url("http://a")
    b = url("http://b")
    assert_equal("/", a.path)
    assert_predicate(a.path, :frozen?)
    a.path = "/x"
    assert_equal("/", b.path)
    assert_equal("", url("foo://h").path)
    assert_predicate(url("foo://h").path, :frozen?)
  end

  SETTER_VALUES = {
    scheme: "https",
    user: "v",
    password: "q",
    userinfo: "v:q",
    host: "example.org",
    hostname: "example.org",
    port: 8080,
    path: "/c d",
    query: "r s",
    fragment: "g h",
  }.freeze

  def test_components_after_a_setter_are_frozen
    SETTER_VALUES.each do |attribute, value|
      ["http://u:p@example.com/a?q#f", "http://a", "foo://h"].each do |str|
        # A special scheme and another cannot be set to each other.
        value = "bar" if attribute == :scheme && str.start_with?("foo:")
        uri = url(str)
        uri.public_send("#{attribute}=", value.is_a?(String) ? value.dup : value)
        assert_frozen_components(uri, "#{str}.#{attribute} = #{value.inspect}")
      end
    end
    uri = url("urn:a:b")
    uri.opaque = "c:d?q".dup
    assert_frozen_components(uri, "urn:a:b.opaque =")
  end

  def test_setters_do_not_freeze_their_values
    SETTER_VALUES.each do |attribute, value|
      next unless value.is_a?(String)
      [value, "%41", "\u00e9", ""].each do |v|
        arg = v.dup
        uri = url("http://u:p@example.com/a?q#f")
        begin
          uri.public_send("#{attribute}=", arg)
        rescue URI::InvalidComponentError
        end
        assert_not_predicate(arg, :frozen?, "#{attribute} = #{v.inspect}")
      end
    end
    arg = "c:d".dup
    url("urn:a:b").opaque = arg
    assert_not_predicate(arg, :frozen?, "opaque =")
    args = ["v".dup, "q".dup]
    url("http://example.com/").userinfo = args
    assert_equal([false, false], args.map(&:frozen?), "userinfo = an array")
  end

  def test_join_does_not_freeze_its_strings
    ["c", "", "?q", "#f", "http://h/", "//h", "/a/b"].each do |ref|
      base = "http://example.com/a".dup
      arg = ref.dup
      URI::WHATWG_PARSER.join(base, arg)
      assert_not_predicate(base, :frozen?, ref)
      assert_not_predicate(arg, :frozen?, ref)
    end
  end

  def test_parse_does_not_freeze_its_string
    ["http://example.com/a?q#f", "http://a", "foo:", "urn:a:b", "http://\u00e9.jp/"].each do |str|
      arg = str.dup
      url(arg)
      assert_not_predicate(arg, :frozen?, str)
    end
  end

  def test_components_of_a_merged_url_are_frozen
    base = url("http://u:p@example.com/a/b?q#f")
    ["c", "../c?r#g", "//h/c", "?r", "#g", "", "https://x/y"].each do |ref|
      assert_frozen_components(base + ref, ref)
      assert_frozen_components(base.merge(url("http://h/c")), ref)
      assert_frozen_components(URI::WHATWG_PARSER.join("http://example.com/a", ref), ref)
    end
    uri = url("http://example.com/a")
    uri.merge!("c?r#g")
    assert_frozen_components(uri, "merge!")
  end

  def test_components_of_a_copy_are_frozen
    uri = url("http://u:p@example.com/a?q#f")
    [uri.dup, uri.clone, Marshal.load(Marshal.dump(uri))].each do |copy|
      assert_frozen_components(copy)
      copy.path = "/b"
      assert_equal("/a", uri.path)
    end
  end

  def test_components_of_a_url_frozen_as_a_whole_are_frozen
    uri = Marshal.load(Marshal.dump(url("http://u:p@example.com/a?q#f"))).freeze
    assert_frozen_components(uri)
    assert_equal("http://u:p@example.com/a?q#f", uri.to_s)
  end

  def test_relative_route_is_not_frozen
    route = url("http://example.com/a/b").route_to("http://example.com/a/c?q#f")
    assert_not_predicate(route.path, :frozen?)
    route.path << "x"
    assert_equal("cx?q#f", route.to_s)
  end

  # --- values that are not strings -----------------------------------

  # A value of any of these classes is converted with #to_str, as Ruby
  # converts an object into a String implicitly.
  class Str
    def initialize(str)
      @str = str
    end

    def to_str
      @str
    end
  end

  class SubString < String
  end

  TO_STR_VALUES = {
    scheme: ["https", "https://u:p@h/a?q#f"],
    user: ["v", "http://v@h/a?q#f"],
    password: ["w", "http://u:w@h/a?q#f"],
    userinfo: ["v:w", "http://v:w@h/a?q#f"],
    host: ["example.org", "http://example.org/a?q#f"],
    hostname: ["example.org", "http://example.org/a?q#f"],
    port: ["8080", "http://h:8080/a?q#f"],
    path: ["/b c", "http://u:p@h/b%20c?q#f"],
    query: ["x=1", "http://u:p@h/a?x=1#f"],
    fragment: ["g h", "http://u:p@h/a?q#g%20h"],
  }.freeze

  def test_setters_convert_a_value_with_to_str
    TO_STR_VALUES.each do |attribute, (value, expected)|
      [Str.new(value), SubString.new(value), Str.new(value.encode("UTF-16LE"))].each do |v|
        assert_set(expected, "http://u:p@h/a?q#f", attribute, v)
      end
    end
    assert_set("urn:b", "urn:a", :opaque, Str.new("b"))
    assert_set("http://v:w@h/a?q#f", "http://u:p@h/a?q#f", :userinfo, [Str.new("v"), Str.new("w")])
    assert_set("http://v@h/a?q#f", "http://u:p@h/a?q#f", :userinfo, [Str.new("v"), nil])
    assert_set("http://h:8080/a?q#f", "http://u:p@h/a?q#f", :port, 8080)
    # hostname= puts an IPv6 address of #to_str in brackets.
    assert_set("http://[::1]/a?q#f", "http://u:p@h/a?q#f", :hostname, Str.new("::1"))
    assert_set("http://[::1]/a?q#f", "http://u:p@h/a?q#f", :hostname, Str.new("[::1]"))
    # A String of an encoding that is not ASCII-compatible is converted too.
    assert_set("http://[::1]/a?q#f", "http://u:p@h/a?q#f", :hostname, "::1".encode("UTF-16LE"))
    assert_set("http://example.org/a?q#f", "http://u:p@h/a?q#f", :hostname, "example.org".encode("UTF-16LE"))
  end

  # The string that #to_str gives is not frozen with the components.
  def test_setters_do_not_freeze_the_string_of_to_str
    TO_STR_VALUES.each do |attribute, (value, _)|
      str = value.dup
      url("http://u:p@h/a?q#f").public_send("#{attribute}=", Str.new(str))
      assert_not_predicate(str, :frozen?, attribute.to_s)
    end
    str = "b".dup
    url("urn:a").opaque = Str.new(str)
    assert_not_predicate(str, :frozen?, "opaque")
  end

  # A value that has no #to_str raises TypeError, as for any implicit
  # conversion into a String, and leaves the URL unchanged.
  def test_setters_raise_type_error_for_a_value_without_to_str
    to_str_of_integer = Str.new(1)
    values = [{a: 1}, :sym, 1, 1.0, Object.new, true, ["a"], to_str_of_integer]
    TO_STR_VALUES.each_key do |attribute|
      values.each do |value|
        next if attribute == :port && value == 1
        next if attribute == :userinfo && value == ["a"]
        assert_type_error("http://u:p@h/a?q#f", attribute, value)
      end
    end
    values.each { |value| assert_type_error("urn:a", :opaque, value) }
    [[1, "w"], ["v", :w], [{a: 1}, nil]].each do |value|
      assert_type_error("http://u:p@h/a?q#f", :userinfo, value)
    end
    [8080.0, Str.new(8080)].each { |value| assert_type_error("http://u:p@h/a?q#f", :port, value) }
  end

  def test_setters_reject_a_value_with_to_str_of_invalid_bytes
    invalid = Str.new("\xFF".dup.force_encoding("UTF-8"))
    TO_STR_VALUES.each_key do |attribute|
      assert_rejected("http://u:p@h/a?q#f", attribute, invalid)
    end
  end

  # --- binary strings ------------------------------------------------

  # A binary string, as one read from a socket or a file, has its bytes
  # that are not ASCII percent-encoded, as the URL Standard percent-encodes
  # the UTF-8 bytes of a character. A byte that is not of UTF-8 is
  # percent-encoded as it is, as Generic#query= does.
  BINARY_VALUES = {
    user: ["\xE3\x81\x82", "http://%E3%81%82@h/a?q#f"],
    password: ["\xE3\x81\x82", "http://u:%E3%81%82@h/a?q#f"],
    userinfo: ["\xE3\x81\x82:\xFF", "http://%E3%81%82:%FF@h/a?q#f"],
    path: ["/\xE3\x81\x82/\xFF", "http://u:p@h/%E3%81%82/%FF?q#f"],
    query: ["q=\xE3\x81\x82&r=\xFF", "http://u:p@h/a?q=%E3%81%82&r=%FF#f"],
    fragment: ["\xE3\x81\x82\xFF", "http://u:p@h/a?q#%E3%81%82%FF"],
  }.freeze

  def test_setters_percent_encode_the_bytes_of_a_binary_string
    BINARY_VALUES.each do |attribute, (value, expected)|
      assert_set(expected, "http://u:p@h/a?q#f", attribute, value.b)
    end
    # The first and the last byte that is not ASCII, and one that is.
    assert_set("http://u:p@h/a?%80#f", "http://u:p@h/a?q#f", :query, "\x80".b)
    assert_set("http://u:p@h/a?%FF#f", "http://u:p@h/a?q#f", :query, "\xFF".b)
    assert_set("http://u:p@h/a?%7F#f", "http://u:p@h/a?q#f", :query, "\x7F".b)
    assert_set("http://u:p@h/a?x=1#f", "http://u:p@h/a?q#f", :query, "x=1".b)
    # A percent-encoded byte in it is left as it is.
    assert_set("http://u:p@h/a?%41%FF#f", "http://u:p@h/a?q#f", :query, "%41\xFF".b)
    assert_set("urn:%E3%81%82", "urn:a", :opaque, "\xE3\x81\x82".b)
    assert_set("foo://h/a?%FF", "foo://h/a", :query, "\xFF".b)
  end

  # The UTF-8 bytes of a character give the URL that the character gives.
  def test_setters_take_a_binary_string_of_utf8_as_its_characters
    BINARY_VALUES.each do |attribute, (value, _)|
      next if value.b.include?("\xFF".b)
      utf8 = value.dup.force_encoding("UTF-8")
      expected = url("http://u:p@h/a?q#f").tap { |u| u.public_send("#{attribute}=", utf8) }.to_s
      assert_set(expected, "http://u:p@h/a?q#f", attribute, value.b)
    end
  end

  # A host is percent-decoded, so the UTF-8 bytes of a domain are the
  # domain, and a byte that is not of UTF-8 makes no host, which the host
  # setters ignore as they ignore "a%FF.jp".
  def test_host_setters_take_a_binary_string_of_a_domain
    %i[host hostname].each do |attribute|
      assert_set("http://xn--wgv71a119e.jp/a?q#f", "http://u:p@h/a?q#f", attribute, "\xE6\x97\xA5\xE6\x9C\xAC\xE8\xAA\x9E.jp".b)
      assert_set("http://example.com/a?q#f", "http://u:p@h/a?q#f", attribute, "EXAMPLE.com".b)
      assert_ignored("http://u:p@h/a?q#f", attribute, "a\xFF.jp".b)
      assert_ignored("http://u:p@h/a?q#f", attribute, "a%FF.jp")
    end
    assert_set("foo://%E3%81%82/a", "foo://h/a", :host, "\xE3\x81\x82".b)
  end

  def test_setters_do_not_change_a_binary_string
    BINARY_VALUES.each do |attribute, (value, _)|
      str = value.b
      url("http://u:p@h/a?q#f").public_send("#{attribute}=", str)
      assert_equal([value.b, Encoding::BINARY, false], [str, str.encoding, str.frozen?], attribute.to_s)
    end
  end

  # A string of another encoding with bytes that are not of it is still
  # rejected.
  def test_setters_reject_a_string_of_invalid_bytes_that_is_not_binary
    %w[UTF-8 EUC-JP Shift_JIS].each do |encoding|
      assert_rejected("http://u:p@h/a?q#f", :query, "\xFF".dup.force_encoding(encoding))
    end
  end

  def assert_type_error(str, attribute, value)
    uri = url(str)
    assert_raise(TypeError, "#{str.dump}.#{attribute} = #{value.inspect}") do
      uri.public_send("#{attribute}=", value)
    end
    assert_equal(url(str).to_s, uri.to_s, "unchanged after #{attribute} = #{value.inspect}")
  end

  def test_components_of_an_rfc3986_uri_are_not_frozen
    uri = URI::RFC3986_PARSER.parse("http://u:p@example.com/a?q#f")
    %i[user password host path query fragment].each do |component|
      assert_not_predicate(uri.public_send(component), :frozen?, component.to_s)
    end
    uri.path << "x"
    assert_equal("http://u:p@example.com/ax?q#f", uri.to_s)
  end
end
