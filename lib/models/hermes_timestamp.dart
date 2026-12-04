DateTime? parseHermesTimestamp(Object? value) {
  final text = value is String ? value.trim() : null;
  final numeric = value is num ? value : num.tryParse(text ?? '');
  if (numeric == null) {
    return text == null ? null : DateTime.tryParse(text);
  }

  // Hermes stores Unix seconds. Some gateways send Unix milliseconds.
  final milliseconds = numeric.abs() < 1000000000000 ? numeric * 1000 : numeric;
  if (!milliseconds.isFinite || milliseconds.abs() > 8640000000000000) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(milliseconds.round());
}
