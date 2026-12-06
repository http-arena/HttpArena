// This is a generated file - do not edit.
//
// Generated from benchmark.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:async' as $async;
import 'dart:core' as $core;

import 'package:grpc/service_api.dart' as $grpc;
import 'package:protobuf/protobuf.dart' as $pb;

import 'benchmark.pb.dart' as $0;

export 'benchmark.pb.dart';

@$pb.GrpcServiceName('benchmark.BenchmarkService')
class BenchmarkServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  BenchmarkServiceClient(super.channel, {super.options, super.interceptors});

  $grpc.ResponseFuture<$0.SumReply> getSum(
    $0.SumRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getSum, request, options: options);
  }

  // method descriptors

  static final _$getSum = $grpc.ClientMethod<$0.SumRequest, $0.SumReply>(
      '/benchmark.BenchmarkService/GetSum',
      ($0.SumRequest value) => value.writeToBuffer(),
      $0.SumReply.fromBuffer);
}

@$pb.GrpcServiceName('benchmark.BenchmarkService')
abstract class BenchmarkServiceBase extends $grpc.Service {
  $core.String get $name => 'benchmark.BenchmarkService';

  BenchmarkServiceBase() {
    $addMethod($grpc.ServiceMethod<$0.SumRequest, $0.SumReply>(
        'GetSum',
        getSum_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.SumRequest.fromBuffer(value),
        ($0.SumReply value) => value.writeToBuffer()));
  }

  $async.Future<$0.SumReply> getSum_Pre(
      $grpc.ServiceCall $call, $async.Future<$0.SumRequest> $request) async {
    return getSum($call, await $request);
  }

  $async.Future<$0.SumReply> getSum(
      $grpc.ServiceCall call, $0.SumRequest request);
}
