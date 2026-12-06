import 'package:dox_grpc/dox_grpc.dart';
import 'package:httparena_dox/app/grpc/generated/benchmark.pbgrpc.dart';

/// benchmark.BenchmarkService, made from protos/benchmark.proto.
class BenchmarkService extends BenchmarkServiceBase {
  /// GetSum: the sum of a and b.
  @override
  Future<SumReply> getSum(ServiceCall call, SumRequest request) async {
    return SumReply(result: request.a + request.b);
  }
}
