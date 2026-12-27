/// Local checks only. The report cannot verify registration with Yandex.
class YandexLoginConfiguration {
  YandexLoginConfiguration({
    required this.platform,
    this.sdkVersion,
    List<String> errors = const [],
    List<String> warnings = const [],
  })  : errors = List.unmodifiable(errors),
        warnings = List.unmodifiable(warnings);

  /// One of `ios`, `android`, or `web`.
  final String platform;

  /// SDK-reported version on iOS, declared Gradle dependency on Android.
  /// Web uses HTTP and has no native SDK.
  final String? sdkVersion;

  /// Stable diagnostic codes. See the README for remediation.
  final List<String> errors;
  final List<String> warnings;

  bool get isValid => errors.isEmpty;
}
