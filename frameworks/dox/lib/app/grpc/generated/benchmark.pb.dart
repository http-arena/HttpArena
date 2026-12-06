// This is a generated file - do not edit.
//
// Generated from benchmark.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

class SumRequest extends $pb.GeneratedMessage {
  factory SumRequest({
    $core.int? a,
    $core.int? b,
  }) {
    final result = SumRequest._();
    if (a != null) result.a = a;
    if (b != null) result.b = b;
    return result;
  }

  SumRequest._();

  factory SumRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SumRequest()..mergeFromBuffer(data, registry);
  factory SumRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SumRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SumRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'benchmark'),
      createEmptyInstance: SumRequest.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'a')
    ..aI(2, _omitFieldNames ? '' : 'b')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SumRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SumRequest copyWith(void Function(SumRequest) updates) =>
      super.copyWith((message) => updates(message as SumRequest)) as SumRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SumRequest() / SumRequest.new instead')
  static SumRequest create() => SumRequest._();
  static $pb.GeneratedMessage $_createMessage() => SumRequest._();
  @$core.override
  SumRequest createEmptyInstance() => SumRequest._();
  @$core.pragma('dart2js:noInline')
  static SumRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SumRequest>(SumRequest.$_createMessage);
  static SumRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get a => $_getIZ(0);
  @$pb.TagNumber(1)
  set a($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasA() => $_has(0);
  @$pb.TagNumber(1)
  void clearA() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get b => $_getIZ(1);
  @$pb.TagNumber(2)
  set b($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasB() => $_has(1);
  @$pb.TagNumber(2)
  void clearB() => $_clearField(2);
}

class SumReply extends $pb.GeneratedMessage {
  factory SumReply({
    $core.int? result,
  }) {
    final result$ = SumReply._();
    if (result != null) result$.result = result;
    return result$;
  }

  SumReply._();

  factory SumReply.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SumReply()..mergeFromBuffer(data, registry);
  factory SumReply.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SumReply()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SumReply',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'benchmark'),
      createEmptyInstance: SumReply.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'result')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SumReply clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SumReply copyWith(void Function(SumReply) updates) =>
      super.copyWith((message) => updates(message as SumReply)) as SumReply;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SumReply() / SumReply.new instead')
  static SumReply create() => SumReply._();
  static $pb.GeneratedMessage $_createMessage() => SumReply._();
  @$core.override
  SumReply createEmptyInstance() => SumReply._();
  @$core.pragma('dart2js:noInline')
  static SumReply getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SumReply>(SumReply.$_createMessage);
  static SumReply? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get result => $_getIZ(0);
  @$pb.TagNumber(1)
  set result($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasResult() => $_has(0);
  @$pb.TagNumber(1)
  void clearResult() => $_clearField(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
