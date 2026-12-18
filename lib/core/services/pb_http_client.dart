import 'package:http/http.dart' as http;

import 'pb_http_client_stub.dart'
    if (dart.library.io) 'pb_http_client_io.dart'
    as impl;

/// Creates a platform-appropriate [http.Client] for PocketBase sync requests.
/// On IO platforms (Android/iOS/Desktop), configures short connect/idle
/// timeouts so dead mobile sockets fail fast instead of hanging indefinitely.
http.Client createPbHttpClient() => impl.createPbHttpClient();
