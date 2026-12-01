import 'bilibili_wbi_signing_service.dart';

/// Fixed user-facing text and separate transport/business status only.
class BilibiliLookupException implements Exception, BilibiliRequestFailure {
  /// 保留上游状态码和传输失败标记，供调用方决定如何重试。
  const BilibiliLookupException(
    this.message, {
    this.httpStatus,
    this.apiCode,
    this.isTransportFailure = false,
  });

  final String message;
  @override
  final int? httpStatus;
  @override
  final int? apiCode;
  final bool isTransportFailure;

  /// 结构化判定明确的站点风控/限流状态码（HTTP 412 或业务 -352 / -779 / -799）。
  bool get isRiskControl =>
      httpStatus == 412 ||
      apiCode == -352 ||
      apiCode == -779 ||
      apiCode == -799;

  @override
  String toString() => message;
}
