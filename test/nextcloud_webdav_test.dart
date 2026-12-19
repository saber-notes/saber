import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nextcloud/nextcloud.dart';
import 'package:nextcloud/webdav.dart';

void main() {
  test('Nextcloud file listings can be parsed', () async {
    final client = NextcloudClient(
      Uri.parse('https://example.com'),
      loginName: 'user',
      password: 'password',
      httpClient: MockClient(
        (_) async => http.Response(
          '<?xml version="1.0"?>'
          '<d:multistatus xmlns:d="DAV:">'
          '<d:response>'
          '<d:href>/remote.php/webdav/Saber/note.sbe</d:href>'
          '<d:propstat>'
          '<d:prop><d:getcontentlength>42</d:getcontentlength></d:prop>'
          '<d:status>HTTP/1.1 200 OK</d:status>'
          '</d:propstat>'
          '</d:response>'
          '</d:multistatus>',
          207,
          headers: {'content-type': 'application/xml; charset=utf-8'},
        ),
      ),
    );

    final listing = await client.webdav.propfind(
      PathUri.parse('Saber'),
      prop: const WebDavPropWithoutValues.fromBools(davGetcontentlength: true),
    );
    final file = listing.toWebDavFiles().single;
    expect(file.path, PathUri.parse('Saber/note.sbe'));
    expect(file.size, 42);
  });
}
