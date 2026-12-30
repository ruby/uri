# frozen_string_literal: false
# = uri/http.rb
#
# Author:: Akira Yamada <akira@ruby-lang.org>
# License:: You can redistribute it and/or modify it under the same term as Ruby.
#
# See URI for general documentation
#

require_relative 'generic'

module URI

  #
  # The syntax of HTTP URIs is defined in RFC1738 section 3.3.
  #
  # Note that the Ruby URI library allows HTTP URLs containing usernames and
  # passwords. This is not legal as per the RFC, but used to be
  # supported in Internet Explorer 5 and 6, before the MS04-004 security
  # update. See <URL:http://support.microsoft.com/kb/834489>.
  #
  class HTTP < Generic
    # A Default port of 80 for URI::HTTP.
    DEFAULT_PORT = 80

    # An Array of the available components for URI::HTTP.
    COMPONENT = %i[
      scheme
      userinfo host port
      path
      query
      fragment
    ].freeze

    #
    # == Description
    #
    # Creates a new URI::HTTP object from components, with syntax checking.
    #
    # The components accepted are userinfo, host, port, path, query, and
    # fragment.
    #
    # The components should be provided either as an Array, or as a Hash
    # with keys formed by preceding the component names with a colon.
    #
    # If an Array is used, the components must be passed in the
    # order <code>[userinfo, host, port, path, query, fragment]</code>.
    #
    # Example:
    #
    #     uri = URI::HTTP.build(host: 'www.example.com', path: '/foo/bar')
    #
    #     uri = URI::HTTP.build([nil, "www.example.com", nil, "/path",
    #       "query", 'fragment'])
    #
    # Currently, if passed userinfo components this method generates
    # invalid HTTP URIs as per RFC 1738.
    #
    def self.build(args)
      tmp = Util.make_components_hash(self, args)
      super(tmp)
    end

    # Do not allow empty host names, as they are not allowed by RFC 3986.
    def check_host(v) # :nodoc:
      ret = super

      if ret && v.empty?
        raise InvalidComponentError,
          "bad component(expected host component): #{v}"
      end

      ret
    end

    # :markup: markdown
    #
    # call-seq:
    #   request_uri -> string or nil
    #
    # Returns the string \URI for an \HTTP request, suitable for use with
    # [Net::HTTP::Get](https://docs.ruby-lang.org/en/master/Net/HTTP/Get.html);
    # the string contains the path and query, if present:
    #
    # ```ruby
    # Fully loaded URI.
    # URI::HTTP.build(
    #   scheme: 'foo',                                        # Scheme replaced by 'http`.
    #   host: 'www.ruby-lang.org',
    #   port: 8443,
    #   path: '/en/documentation/',
    #   query: 'lang=ruby',
    #   fragment: 'api'
    # ).request_uri                                           # => "/en/documentation/?lang=ruby"
    # # Path only.
    # URI::HTTP.build(path: '/en/documentation/').request_uri # => "/en/documentation/"
    # # Query only.
    # URI::HTTP.build(query: 'lang=ruby').request_uri         # => "/?lang=ruby"
    # # Neither.
    # URI::HTTP.build({}).request_uri                         # => "/"
    # ```
    #
    def request_uri
      return unless @path

      url = @query ? "#@path?#@query" : @path.dup
      url.start_with?(?/.freeze) ? url : ?/ + url
    end

    # :markup: markdown
    #
    # call-seq:
    #   authority -> string or nil
    #
    # Returns the authority string for a \URI::HTTP object;
    # see [RFC 3986, "Authority"](https://www.rfc-editor.org/rfc/rfc3986#section-3.2).
    #
    # The authority string includes the host and port, if present:
    #
    # ```ruby
    # URI::HTTP.build(host: 'example.com', port: 8080).authority # => "example.com:8080"
    # URI::HTTP.build(host: 'example.com').authority             # => "example.com"
    # URI::HTTP.build(port: 8080).authority                      # => ":8080"
    # ```
    #
    # Omits the default port (`80` for \URI::HTTP, `443` for \URI::HTTPS):
    #
    # ```ruby
    # URI::HTTP.build(host: 'example.com', port: 80).authority  # => "example.com"
    # ```
    #
    # Returns `nil` if neither host nor port present:
    #
    # ```ruby
    # URI::HTTP.build(fragment: 'foo').authority                 # => nil
    # ```
    #
    def authority
      if port == default_port
        host
      else
        "#{host}:#{port}"
      end
    end

    #
    # == Description
    #
    # Returns the origin for an HTTP uri, as defined in
    # https://www.rfc-editor.org/rfc/rfc6454.
    #
    #
    # Example:
    #
    #     URI::HTTP.build(host: 'www.example.com', path: '/foo/bar').origin #=> "http://www.example.com"
    #     URI::HTTP.build(host: 'www.example.com', port: 8000, path: '/foo/bar').origin #=> "http://www.example.com:8000"
    #     URI::HTTP.build(host: 'www.example.com', port: 80, path: '/foo/bar').origin #=> "http://www.example.com"
    #     URI::HTTPS.build(host: 'www.example.com', path: '/foo/bar').origin #=> "https://www.example.com"
    #
    def origin
      "#{scheme}://#{authority}"
    end
  end

  register_scheme 'HTTP', HTTP
end
