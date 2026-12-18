import 'bodock_local_html_host.dart';

class _StubBodockLocalHtmlHost implements BodockLocalHtmlHost {
  const _StubBodockLocalHtmlHost();

  @override
  Future<BodockHostedHtmlHandle> hostViaLoopbackHttp(String html) {
    throw UnsupportedError('Loopback HTTP hosting is not supported on Web.');
  }

  @override
  Future<BodockHostedHtmlHandle> hostViaTempFile(String html) {
    throw UnsupportedError('Temporary file hosting is not supported on Web.');
  }
}

BodockLocalHtmlHost createPlatformLocalHtmlHost() =>
    const _StubBodockLocalHtmlHost();
