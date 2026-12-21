/// How one active row is named, compared and numbered. A plain collaborator
/// of the provider; it only needs the row type's fields.
class RowIdentity<T extends Object> {
  RowIdentity({
    required String Function(T row) packageOf,
    required String Function(T row) idOf,
    required int? Function(T row) rowIdOf,
    int Function()? nowMicros,
  }) : _packageOf = packageOf,
       _idOf = idOf,
       _rowIdOf = rowIdOf,
       _nowMicros = nowMicros ?? _systemMicros;

  static int _systemMicros() => DateTime.now().microsecondsSinceEpoch;

  final String Function(T row) _packageOf;
  final String Function(T row) _idOf;
  final int? Function(T row) _rowIdOf;
  final int Function() _nowMicros;

  /// The last row id handed out. Ids come from the clock in microseconds, kept
  /// strictly increasing, and are raised above every stored id when the list
  /// loads, so a row never gets the id of another one, living or dismissed.
  int _lastRowId = 0;

  /// Names one active row in the snooze, hold and tray-key maps. The row id
  /// is part of it: two rows can share a package and id, and a snooze on one
  /// must not hide the other.
  String snoozeKey(T n) =>
      _rowIdOf(n) == null
          ? '${_packageOf(n)}|${_idOf(n)}'
          : '${_packageOf(n)}|${_idOf(n)}#${_rowIdOf(n)}';

  int newRowId() {
    final now = _nowMicros();
    return _lastRowId = now > _lastRowId ? now : _lastRowId + 1;
  }

  /// Raises the counter above a stored id.
  void noteRowId(int rowId) {
    if (rowId > _lastRowId) _lastRowId = rowId;
  }

  /// The same row: by row id when both have one, else by package and id.
  bool sameRow(T a, T b) =>
      _rowIdOf(a) != null && _rowIdOf(b) != null
          ? _rowIdOf(a) == _rowIdOf(b)
          : _packageOf(a) == _packageOf(b) && _idOf(a) == _idOf(b);
}
