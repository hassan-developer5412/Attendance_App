import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/repositories/lab_inventory_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

/// Manages laboratory inventory items backed by [LabInventoryRepository].
///
/// `InstituteStore` already manages seven directory entities, so lab
/// inventory has its own dedicated store following the exact same state
/// pattern (see [InstituteStore] and [LeaveStore]).
///
/// Every mutation delegates to the repository, which queues a Supabase sync
/// record via [SyncService.schedulePush] (see `lab_inventory_repository.dart`),
/// so changes sync to the cloud once the device is back online.
class LabInventoryStore extends ChangeNotifier {
  LabInventoryStore({LabInventoryRepository? repository})
      : _repository = repository ?? LabInventoryRepository();

  final LabInventoryRepository _repository;

  final List<LabInventory> _items = [];

  /// Whether the current user holds an active institute-wide role.
  /// Institute-wide users bypass department scoping and see all items.
  bool get _isInstituteWide {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return false;
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role = PermissionService.instance.roleById(roleId);
      return role != null && !role.isDeleted && role.isInstituteWide;
    });
  }

  /// Department ids the current user is assigned to.
  /// Empty when unauthenticated, suspended, or not assigned to any department.
  List<String> get _departmentIds {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return const <String>[];
    return PermissionService.instance.departmentIdsForUser(uid).toList();
  }

  /// Returns [items] filtered to the user's assigned [departmentId]s unless the
  /// user holds an institute-wide role. Non-institute-wide users with no
  /// assigned departments receive an empty list (fail-closed).
  List<T> _scopeByDepartment<T>(
    List<T> items,
    String? Function(T) departmentIdOf,
  ) {
    if (_isInstituteWide) return List.unmodifiable(items);
    final depts = _departmentIds;
    if (depts.isEmpty) return <T>[];
    return List.unmodifiable(
      items.where((item) {
            final d = departmentIdOf(item);
            return d != null && depts.contains(d);
          }).toList(),
    );
  }

  /// All non-deleted inventory items, most recently added first.
  /// Department-scoped unless the user holds an institute-wide role.
  List<LabInventory> get items =>
      _scopeByDepartment(_items, (i) => i.departmentId);

  /// Items whose current stock is at or below the reorder level.
  List<LabInventory> get lowStockItems {
    final lowStock = _scopeByDepartment(_items, (item) => item.departmentId)
        .where(
            (item) => !item.isDeleted && item.currentStock <= item.reorderLevel)
        .toList();
    lowStock.sort((a, b) => a.currentStock.compareTo(b.currentStock));
    return lowStock;
  }

  /// Inventory items for the given department, excluding soft-deleted items.
  /// Respects department scoping: non-institute-wide users only see items for
  /// departments they are assigned to.
  List<LabInventory> itemsForDepartment(String departmentId) {
    final scoped = _scopeByDepartment(_items, (item) => item.departmentId);
    return scoped
        .where((item) => !item.isDeleted && item.departmentId == departmentId)
        .toList();
  }

  int get itemCount => _items.where((item) => !item.isDeleted).length;
  int get lowStockCount => lowStockItems.length;

  /// Returns the item with [id], or null when it is not loaded.
  LabInventory? itemById(String id) {
    if (id.isEmpty) return null;
    try {
      return _items.where((item) => item.id == id).first;
    } on StateError {
      return null;
    }
  }

  bool _itemsEqual(List<LabInventory> a, List<LabInventory> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i].toMap(), b[i].toMap())) return false;
    }
    return true;
  }

  /// Loads inventory items from the local database.
  ///
  /// When [departmentId] is provided, only items for that department are
  /// loaded; otherwise all items are loaded. When [silent] is `true`, only
  /// calls [notifyListeners] if the loaded items actually changed.
  Future<void> init({String? departmentId, bool silent = false}) async {
    final loaded = departmentId == null || departmentId.isEmpty
        ? await _repository.getAll()
        : await _repository.getByDepartment(departmentId);
    final changed = !silent || !_itemsEqual(_items, loaded);
    _items
      ..clear()
      ..addAll(loaded);
    if (changed) {
      notifyListeners();
    }
  }

  /// Creates a new inventory item.
  ///
  /// The repository persists the item to SQLite and queues a Supabase sync
  /// record for the insert.
  Future<void> addLabInventory({
    required String itemName,
    required String departmentId,
    required InventoryCategory category,
    required double currentStock,
    required String unit,
    required double reorderLevel,
  }) async {
    final item = LabInventory(
      itemName: itemName.trim(),
      departmentId: departmentId,
      category: category,
      currentStock: currentStock,
      unit: unit.trim().isNotEmpty ? unit.trim() : 'pcs',
      reorderLevel: reorderLevel,
    );
    await _repository.insert(item);
    _items.insert(0, item);
    notifyListeners();
  }

  /// Updates an existing inventory item.
  ///
  /// The repository persists the change to SQLite and queues a Supabase sync
  /// record for the update.
  Future<void> updateLabInventory(LabInventory updated) async {
    await _repository.update(updated);
    final idx = _items.indexWhere((item) => item.id == updated.id);
    if (idx >= 0) {
      _items[idx] = updated;
      notifyListeners();
    }
  }

  /// Soft-deletes the inventory item with [id].
  ///
  /// The repository marks the row deleted in SQLite and queues a Supabase
  /// sync record for the deletion.
  Future<void> deleteLabInventory(String id) async {
    await _repository.softDelete(id);
    _items.removeWhere((item) => item.id == id);
    notifyListeners();
  }
}
