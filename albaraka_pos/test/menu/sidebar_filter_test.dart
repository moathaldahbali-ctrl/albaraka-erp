import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:albaraka_pos/models/sidebar_item.dart';

void main() {
  final allItems = [
    SidebarItem(
      'فاتورة جديدة',
      Icons.add,
      () {},
      enabled: true,
      permission: 'sales.create',
    ),
    SidebarItem(
      'مرتجع مبيعات',
      Icons.assignment_return,
      () {},
      enabled: false,
      permission: 'sales.return',
    ),
    SidebarItem(
      'فاتورة مشتريات',
      Icons.shopping_bag,
      () {},
      enabled: false,
      permission: 'products.edit',
    ),
    SidebarItem(
      'عنصر بدون صلاحية محددة',
      Icons.settings,
      () {},
      enabled: true,
    ),
  ];

  test('العناصر غير المنفذة تظهر حتى دون امتلاك صلاحياتها', () {
    final visible = filterSidebarItems(allItems, (_) => false);
    final labels = visible.map((item) => item.label).toList();

    expect(labels, contains('مرتجع مبيعات'));
    expect(labels, contains('فاتورة مشتريات'));
  });

  test('العنصر المنفذ المسموح يظهر', () {
    final visible = filterSidebarItems(
      allItems,
      (slug) => slug == 'sales.create',
    );

    expect(
      visible.map((item) => item.label),
      contains('فاتورة جديدة'),
    );
  });

  test('العنصر المنفذ غير المسموح لا يظهر', () {
    final visible = filterSidebarItems(allItems, (_) => false);

    expect(
      visible.map((item) => item.label),
      isNot(contains('فاتورة جديدة')),
    );
  });

  test('العنصر المنفذ دون صلاحية محددة يظهر', () {
    final visible = filterSidebarItems(allItems, (_) => false);

    expect(
      visible.map((item) => item.label),
      contains('عنصر بدون صلاحية محددة'),
    );
  });
}