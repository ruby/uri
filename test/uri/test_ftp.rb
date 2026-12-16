# frozen_string_literal: false
require 'test/unit'
require 'uri/ftp'

class URI::TestFTP < Test::Unit::TestCase
  def setup
  end

  def test_parse
    url = URI.parse('ftp://user:pass@host.com/abc/def')
    assert_kind_of(URI::FTP, url)

    exp = [
      'ftp',
      'user:pass', 'host.com', URI::FTP.default_port,
      'abc/def', nil,
    ]
    ary = [
      url.scheme, url.userinfo, url.host, url.port,
      url.path, url.opaque
    ]
    assert_equal(exp, ary)

    assert_equal('user', url.user)
    assert_equal('pass', url.password)
  end

  def test_parse_invalid
    assert_raise(URI::InvalidURIError) {URI.parse('ftp:example')}
  end

  def test_paths
    # If you think what's below is wrong, please read RubyForge bug 2055,
    # RFC 1738 section 3.2.2, and RFC 2396.
    u = URI.parse('ftp://ftp.example.com/foo/bar/file.ext')
    assert_equal('foo/bar/file.ext', u.path)
    u = URI.parse('ftp://ftp.example.com//foo/bar/file.ext')
    assert_equal('/foo/bar/file.ext', u.path)
    u = URI.parse('ftp://ftp.example.com/%2Ffoo/bar/file.ext')
    assert_equal('/foo/bar/file.ext', u.path)
  end

  def test_assemble
    # uri/ftp is conservative and uses the older RFC 1738 rules, rather than
    # assuming everyone else has implemented RFC 2396.
    uri = URI::FTP.build(['user:password', 'ftp.example.com', nil,
                         '/path/file.zip', 'i'])
    assert_equal('ftp://user:password@ftp.example.com/%2Fpath/file.zip;type=i',
                 uri.to_s)
  end

  def test_assemble_without_path
    uri = URI::FTP.build(host: 'ftp.example.com')
    assert_equal('ftp://ftp.example.com/', uri.to_s)
    assert_equal('', uri.path)

    uri = URI::FTP.build([nil, 'ftp.example.com', nil, nil, nil])
    assert_equal('ftp://ftp.example.com/', uri.to_s)

    uri = URI::FTP.build(host: 'ftp.example.com', typecode: 'i')
    assert_equal('ftp://ftp.example.com/;type=i', uri.to_s)
    assert_equal('i', uri.typecode)
  end

  def test_assemble_with_empty_and_root_path
    assert_equal('ftp://ftp.example.com/', URI::FTP.build(host: 'ftp.example.com', path: '').to_s)
    assert_equal('ftp://ftp.example.com/%2F', URI::FTP.build(host: 'ftp.example.com', path: '/').to_s)
  end

  def test_select
    assert_equal(['ftp', 'a.b.c', 21], URI.parse('ftp://a.b.c/').select(:scheme, :host, :port))
    u = URI.parse('ftp://a.b.c/')
    ary = u.component.collect {|c| u.send(c)}
    assert_equal(ary, u.select(*u.component))
    assert_raise(ArgumentError) do
      u.select(:scheme, :host, :not_exist, :port)
    end
  end
end
