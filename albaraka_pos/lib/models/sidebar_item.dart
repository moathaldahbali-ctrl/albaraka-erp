import 'package:flutter/material.dart';

class SidebarItem {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool enabled;
  final String? permission;

  SidebarItem(
    this.label,
    this.icon,
    this.onTap, {
    this.enabled = false,
    this.permission,
  });
}

/// العناصر غير المنفذة تظهر دائمًا.
/// العناصر المنفذة دون صلاحية محددة تظهر دائمًا.
/// العناصر المنفذة ذات الصلاحية تظهر عند امتلاكها فقط.
List<SidebarItem> filterSidebarItems(
  List<SidebarItem> allItems,
  bool Function(String) hasPermission,
) {
  return allItems.where((item) {
    if (!item.enabled) return true;
    if (item.permission == null) return true;
    return hasPermission(item.permission!);
  }).toList();
}