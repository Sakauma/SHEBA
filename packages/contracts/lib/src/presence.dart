// SPDX-License-Identifier: AGPL-3.0-only

/// Distinguishes explicit values (including zero) from missing or inherited
/// data across account snapshots and catalogs.
sealed class DataPresence<T> {
  const DataPresence();

  const factory DataPresence.present(T value) = DataPresent<T>;
  const factory DataPresence.missing({String? reason}) = DataMissing<T>;
  const factory DataPresence.inherited({
    required T value,
    required String fromSnapshotId,
  }) = DataInherited<T>;

  bool get isPresent => this is DataPresent<T>;
  bool get isMissing => this is DataMissing<T>;
  bool get isInherited => this is DataInherited<T>;

  T? get valueOrNull => switch (this) {
        DataPresent<T>(:final value) => value,
        DataInherited<T>(:final value) => value,
        DataMissing<T>() => null,
      };
}

final class DataPresent<T> extends DataPresence<T> {
  const DataPresent(this.value);

  final T value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is DataPresent<T> && other.value == value;

  @override
  int get hashCode => Object.hash(DataPresent, value);

  @override
  String toString() => 'DataPresent($value)';
}

final class DataMissing<T> extends DataPresence<T> {
  const DataMissing({this.reason});

  final String? reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DataMissing<T> && other.reason == reason;

  @override
  int get hashCode => Object.hash(DataMissing, reason);

  @override
  String toString() =>
      reason == null ? 'DataMissing()' : 'DataMissing($reason)';
}

final class DataInherited<T> extends DataPresence<T> {
  const DataInherited({
    required this.value,
    required this.fromSnapshotId,
  });

  final T value;
  final String fromSnapshotId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DataInherited<T> &&
          other.value == value &&
          other.fromSnapshotId == fromSnapshotId;

  @override
  int get hashCode => Object.hash(DataInherited, value, fromSnapshotId);

  @override
  String toString() =>
      'DataInherited($value, fromSnapshotId: $fromSnapshotId)';
}
