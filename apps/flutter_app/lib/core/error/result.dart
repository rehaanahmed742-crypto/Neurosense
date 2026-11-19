/// A tiny Result type so failures are explicit instead of thrown across layers.
sealed class Result<T> {
  const Result();
}

final class Success<T> extends Result<T> {
  const Success(this.value);
  final T value;
}

final class Failure<T> extends Result<T> {
  const Failure(this.message, {this.code});
  final String message;
  final String? code;
}

R whenResult<T, R>(
  Result<T> result, {
  required R Function(T value) success,
  required R Function(String message, String? code) failure,
}) {
  return switch (result) {
    Success<T>(:final value) => success(value),
    Failure<T>(:final message, :final code) => failure(message, code),
  };
}
