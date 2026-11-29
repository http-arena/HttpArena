import 'package:dox_core/dox_core.dart';
import 'package:httparena_dox/constants/http_ports.dart';
import 'package:httparena_dox/generated/container.g.dart';
import 'package:httparena_dox/generated/dtos.g.dart';

AppConfig appConfig = AppConfig(
  appKey: 'httparenahttparenahttparena12345',

  /// One process serves both ports: 8080 for HTTP/1.1 and 8082 for h2c.
  /// With http2 on, each port takes HTTP/1.1 and HTTP/2.
  serverPort: HttpPorts.http1,
  additionalPorts: <int>[HttpPorts.h2c],
  http2: true,

  /// gzip a response on a Rust thread when the client asks for gzip.
  compress: true,

  /// One isolate group per core: each isolate has its own heap and GC.
  flags: CoreFlags(isolateGroups: true),

  /// Every @Inject class, router, provider and @Serialize() writer,
  /// from lib/generated/container.g.dart (made by build_runner).
  container: registerContainer,

  /// Every @Dto, from lib/generated/dtos.g.dart (made by build_runner).
  dtos: dtos,
);
