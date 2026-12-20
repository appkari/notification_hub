import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/row_identity.dart';

class Row0 {
  Row0(this.pkg, this.id, [this.rowId]);
  final String pkg;
  final String id;
  final int? rowId;
}

RowIdentity<Row0> make([int Function()? now]) => RowIdentity<Row0>(
  packageOf: (r) => r.pkg,
  idOf: (r) => r.id,
  rowIdOf: (r) => r.rowId,
  nowMicros: now,
);

void main() {
  test('the key is package|id, with the row id after a hash when set', () {
    final ids = make();
    expect(ids.snoozeKey(Row0('p', '1')), 'p|1');
    expect(ids.snoozeKey(Row0('p', '1', 7)), 'p|1#7');
    expect(ids.snoozeKey(Row0('p', '1', 0)), 'p|1#0');
  });

  test('rows are the same by row id when both have one', () {
    final ids = make();
    expect(ids.sameRow(Row0('p', '1', 5), Row0('q', '2', 5)), isTrue);
    expect(ids.sameRow(Row0('p', '1', 5), Row0('p', '1', 6)), isFalse);
  });

  test('without a row id on both sides package and id decide', () {
    final ids = make();
    expect(ids.sameRow(Row0('p', '1'), Row0('p', '1', 6)), isTrue);
    expect(ids.sameRow(Row0('p', '1', 6), Row0('p', '1')), isTrue);
    expect(ids.sameRow(Row0('p', '1'), Row0('p', '2')), isFalse);
    expect(ids.sameRow(Row0('p', '1'), Row0('q', '1')), isFalse);
  });

  test('new ids follow the clock and never repeat when it stands still', () {
    var t = 100;
    final ids = make(() => t);
    expect(ids.newRowId(), 100);
    expect(ids.newRowId(), 101);
    expect(ids.newRowId(), 102);
    t = 90; // the clock went back
    expect(ids.newRowId(), 103);
    t = 500;
    expect(ids.newRowId(), 500);
  });

  test('noting a stored id raises the counter, a lower one does not', () {
    var t = 10;
    final ids = make(() => t);
    ids.noteRowId(1000);
    expect(ids.newRowId(), 1001);
    ids.noteRowId(5);
    expect(ids.newRowId(), 1002);
  });

  test('the default clock gives increasing microsecond ids', () {
    final ids = make();
    final a = ids.newRowId();
    final b = ids.newRowId();
    expect(b, greaterThan(a));
    expect(a, greaterThan(1600000000000000));
  });
}
