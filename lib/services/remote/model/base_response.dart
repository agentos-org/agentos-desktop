/// Base response model
/// 
/// Standard format of all API responses: {code, message, data}
class BaseResponse<T> {
  /// Status code
  final int code;

  /// Response information
  final String message;

  /// Response data
  final T? data;

  BaseResponse({
    required this.code,
    required this.message,
    this.data,
  });

  factory BaseResponse.fromJson(
    Map<String, dynamic> json,
    T Function(dynamic)? fromJsonT,
  ) {
    T? data;
    if (json['data'] != null && fromJsonT != null) {
      data = fromJsonT(json['data']);
    } else if (json['data'] != null) {
      data = json['data'] as T?;
    }

    return BaseResponse<T>(
      code: json['code'] as int? ?? 0,
      message: json['message'] as String? ?? json['msg'] as String? ?? '',
      data: data,
    );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'message': message,
        if (data != null) 'data': data,
      };

  /// Whether it succeeded
  bool get isSuccess => code == 0 || code == 200;

  /// Whether it failed
  bool get isFailure => !isSuccess;
}
