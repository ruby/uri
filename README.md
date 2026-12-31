# URI

[![CI](https://github.com/ruby/uri/actions/workflows/test.yml/badge.svg)](https://github.com/ruby/uri/actions/workflows/test.yml)
[![Yard Docs](https://img.shields.io/badge/docs-exist-blue.svg)](https://ruby.github.io/uri/)

URI is a module providing classes to handle Uniform Resource Identifiers [RFC3986](http://tools.ietf.org/html/rfc3986).

## Features

* Uniform way of handling URIs.
* Flexibility to introduce custom URI schemes.
* Flexibility to have an alternate URI::Parser (or just different patterns and regexp's).

## Installation

Add this line to your application's Gemfile:

```ruby
gem 'uri'
```

And then execute:

    $ bundle

Or install it yourself as:

    $ gem install uri

## Usage

```ruby
require 'uri'

uri = URI("http://foo.com/posts?id=30&limit=5#time=1305298413")
#=> #<URI::HTTP http://foo.com/posts?id=30&limit=5#time=1305298413>

uri.scheme    #=> "http"
uri.host      #=> "foo.com"
uri.path      #=> "/posts"
uri.query     #=> "id=30&limit=5"
uri.fragment  #=> "time=1305298413"

uri.to_s      #=> "http://foo.com/posts?id=30&limit=5#time=1305298413"
```

### WHATWG URL Standard

`URI()`, `URI.parse`, `URI.split` and `URI.join` parse URLs as web browsers do, following the [WHATWG URL Standard](https://url.spec.whatwg.org/), including domain to ASCII (IDNA, [UTS #46](https://www.unicode.org/reports/tr46/)) for non-ASCII domains. IDNA uses the Unicode data of the running Ruby, so a domain with a character added in a later version of Unicode than `RbConfig::CONFIG["UNICODE_VERSION"]`, or than that of the data bundled for IDNA (18.0.0), is invalid:

```ruby
URI("HTTP://EXAMPLE.com:80/a/../b c")
#=> #<URI::HTTP http://example.com/b%20c>
URI("http://0x7f.1/")
#=> #<URI::HTTP http://127.0.0.1/>
URI("http://日本語.jp/").host
#=> "xn--wgv71a119e.jp"
```

The URL Standard has no relative URL without a base URL, so a relative reference, a string without a scheme by the URL Standard, is parsed by `URI::RFC3986_PARSER`. A relative URI, such as one that `URI::Generic#route_to` returns, is bound to `URI::RFC3986_PARSER`, and is resolved by the URL Standard against a URL. A string merged into a relative URI is parsed by `URI.parser`, as `URI.join` parses it:

```ruby
URI("/relative")
#=> #<URI::Generic /relative>
URI.join("http://example.com/a/b", "../c")
#=> #<URI::HTTP http://example.com/c>
URI("http://example.com/a") + "//0x7f.1/"
#=> #<URI::HTTP http://127.0.0.1/>
URI("/relative") + "http://0x7f.1/"
#=> #<URI::HTTP http://127.0.0.1/>
```

`URI.parser = URI::RFC3986_PARSER` switches `URI()`, `URI.parse`, `URI.split`, `URI.join` and the building of URIs below back to RFC 3986 for the whole process; `URI.parser = URI::DEFAULT_PARSER` switches them to the URL Standard again.

Only http, https, ws, wss, ftp and file URLs become instances of their scheme's class. Other schemes, mailto and ldap among them, become `URI::Generic`, since `URI::MailTo` and `URI::LDAP` interpret their components by their own RFCs. Code that relies on those classes no longer works for such URLs. `URI::RFC3986_PARSER` still parses them into those classes.

A class registered with `URI.register_scheme` is not used for a URL either. A URL of http, https, ws, wss, ftp or file is of the class of the URI module for its scheme, even when another class is registered for the scheme, and a URL of any other scheme is a `URI::Generic`. `URI::RFC3986_PARSER` still uses the registered class:

```ruby
class MyHTTP < URI::HTTP; end
URI.register_scheme("HTTP", MyHTTP)
URI("http://example.com/").class                     #=> URI::HTTP
URI::RFC3986_PARSER.parse("http://example.com/").class #=> MyHTTP
```

A URI built with such a class, as `MyHTTP.build(host: "example.com")`, is not a URL either, but a URI of `URI::RFC3986_PARSER`, so it is not `==` to the URL of the same string.

An ftp URL is a `URI::FTP` that keeps the API of RFC 1738: a `;type=a`, `;type=i` or `;type=d` at the end of the path is its typecode, and `#path` is from the login directory, with a leading `%2F` for the root directory. Its string is that of the URL Standard, so `URI.open("ftp://...")` of open-uri works as before:

```ruby
uri = URI("FTP://Example.com:21/%2Fpub/./ruby;type=i")
#=> #<URI::FTP ftp://example.com/%2Fpub/ruby;type=i>
uri.path     #=> "/pub/ruby"
uri.typecode #=> "i"
```

While `URI.parser` is `URI::WHATWG_PARSER`, `URI::Generic.build`, `URI::Generic.new` without a parser and the `build` methods of `URI::HTTP`, `URI::HTTPS`, `URI::WS`, `URI::WSS`, `URI::FTP` and `URI::File` build an absolute URI as a URL, as if its string were parsed. So does `URI::Generic.new` given `URI::WHATWG_PARSER`. A relative URI, a URI without a host of a special scheme other than file, which is no URL, and a URI of the other classes are bound to `URI::RFC3986_PARSER`. Components that make no URL raise `URI::InvalidComponentError`, and so do components whose string is read with one of them as part of another, as a userinfo with a `/` ends the authority, so that the URL would have another host than the one given:

```ruby
URI::HTTP.build(host: "0x7f.1", path: "/a/../b")
#=> #<URI::HTTP http://127.0.0.1/b>
URI::HTTP.build(path: "/a", query: "b").request_uri
#=> "/a?b"
URI::Generic.new("http", "evil.example/", "example.com", nil, nil, "/", nil, nil, nil)
# raises URI::InvalidComponentError, as "http://evil.example/@example.com/" has the host "evil.example"
```

The setters of a URL follow the setters of the URL Standard. A value that the URL Standard ignores leaves the URL unchanged. A value that is not a String is converted with `to_str`, as Ruby converts an object into a String implicitly, besides an Integer for `port=` and an Array of the user and the password for `userinfo=`; any other value, such as a Hash or a Symbol, raises `TypeError`. A binary string, as one read from a socket or a file, has its bytes that are not ASCII percent-encoded, which gives the URL of the characters of UTF-8 bytes:

```ruby
uri = URI("http://example.com/")
uri.host = "日本語.jp"
uri.port = "8080abc"
uri.to_s  #=> "http://xn--wgv71a119e.jp:8080/"
uri.port = "abc"
uri.to_s  #=> "http://xn--wgv71a119e.jp:8080/"
uri.query = "q=\xE3\x81\x82&r=\xFF".b
uri.to_s  #=> "http://xn--wgv71a119e.jp:8080/?q=%E3%81%82&r=%FF"
```

The URL Standard has no setter for an opaque path. `opaque=` parses the URL again with the value, as the `href` setter does, and raises `URI::InvalidComponentError` for a value that the `href` setter would reject or that changes another component, and for a URL without an opaque path:

```ruby
uri = URI("urn:a:b#f")
uri.opaque = "c:d?q"
uri.to_s  #=> "urn:c:d?q#f"
uri.opaque = "/x"  # raises URI::InvalidComponentError
```

Unlike the URL Standard, and as for any URI (CVE-2025-27221), `host=`, `hostname=` and `port=` clear the user and the password, and `user=` clears the password, so that the credentials are not sent to another host:

```ruby
uri = URI::WHATWG_PARSER.parse("http://user:secret@example.com/")
uri.host = "example.org"
uri.to_s  #=> "http://example.org/"
```

A URL changes only through its setters, as in the URL Standard, so its components are frozen strings. Changing one in place would skip the percent-encoding and the validation of its setter:

```ruby
uri = URI::WHATWG_PARSER.parse("http://example.com/a")
uri.path << "b"  # raises FrozenError
uri.path += "b"
uri.to_s  #=> "http://example.com/ab"
```

As for any URI, `scheme=` does not change the class of the object. Parse the URI again to get the class of its new scheme, before handing it to code that checks the class, such as open-uri, which uses TLS for a `URI::HTTPS` only:

```ruby
uri = URI("http://example.com/")
uri.scheme = "https"
uri           #=> #<URI::HTTP https://example.com/>
URI(uri.to_s) #=> #<URI::HTTPS https://example.com/>
```

Two URLs are `==` when their strings are, whatever their classes, and `eql?` when their classes also are, so `hash` is that of the string. A URL is never `==` to a URI of `URI::RFC3986_PARSER`, even with the same string, as their components are read by different rules:

```ruby
uri = URI("http://example.com/")
uri.scheme = "https"
uri == URI("https://example.com/")      #=> true
uri.eql?(URI("https://example.com/"))   #=> false
URI("http://example.com/") == URI::RFC3986_PARSER.parse("http://example.com/")  #=> false
```

IDNA and its Unicode data are loaded when a domain that is not ASCII is first parsed, so `require "uri"` does not load them. Before Ruby 4.0, a non-main Ractor cannot load them, and parsing such a domain there first raises `Ractor::UnsafeError`; call `URI::WHATWG_Parser.load_unicode_data` in the main Ractor beforehand:

```ruby
URI::WHATWG_Parser.load_unicode_data
Ractor.new { URI::WHATWG_PARSER.parse("http://日本語.jp/").host }.take  #=> "xn--wgv71a119e.jp"
```

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake test` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

`rake test:wpt` runs the conformance tests of `URI::WHATWG_PARSER`, the default parser: web-platform-tests' `urltestdata.json`, `toascii.json` and `setters_tests.json`, and Unicode's `IdnaTestV2.txt` and `NormalizationTest.txt` (the latter for the Unicode version of the running Ruby; the cases of the former that succeed with a character unknown to it are not run). It fetches them over the network, unless `WPT_URLTESTDATA`, `WPT_TOASCII`, `WPT_SETTERS`, `IDNA_TEST_V2` and `NORMALIZATION_TEST` name local files. The cases that are known to fail are listed in `test/wpt/urltestdata_exclusions.json` and `test/wpt/setters_tests_exclusions.json`; regenerate them with `rake test:wpt:update_exclusions`.

The Unicode data that IDNA needs and Ruby has not, the Bidi_Class and Joining_Type values in `lib/uri/whatwg_parser/idna_data.rb`, is generated by `rake idna:generate`. Set `UNICODE_VERSION` (for example `UNICODE_VERSION=18.0.0`) to generate it for another version of Unicode.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and tags, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/ruby/uri.
