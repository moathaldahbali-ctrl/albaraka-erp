import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('POS activity query excludes ERP-local-only invoices', () async {
    final sourceFile = File('lib/screens/reports/pos_activity_screen.dart');
    expect(await sourceFile.exists(), isTrue);

    final source = await sourceFile.readAsString();
    const guardedPredicate =
        r"WHERE 1=1 AND s.status != 'erp_local_only' $where";
    const oldPredicate = r'WHERE 1=1 $where';

    expect(source.split(guardedPredicate).length - 1, 1);
    expect(source, isNot(contains(oldPredicate)));
  });
}
