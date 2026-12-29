import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

class LabInventoryRepository {
  LabInventoryRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user can manage
  /// lab inventory. Fail-closed: unauthenticated or suspended users are denied.
  void _requireLabManage({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
          PermissionCodes.labManage,
          departmentId: departmentId,
        )) {
      throw PermissionDeniedException(PermissionCodes.labManage,
          departmentId: departmentId);
    }
  }

  Future<List<LabInventory>> getAll({bool includeDeleted = false}) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'lab_inventory',
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'item_name ASC',
    );
    return rows.map(LabInventory.fromMap).toList();
  }

  Future<LabInventory?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'lab_inventory',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return LabInventory.fromMap(rows.first);
  }

  Future<List<LabInventory>> getByDepartment(String departmentId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'lab_inventory',
      where: 'department_id = ? AND is_deleted = 0',
      whereArgs: [departmentId],
      orderBy: 'item_name ASC',
    );
    return rows.map(LabInventory.fromMap).toList();
  }

  Future<List<LabInventory>> getByCategory(InventoryCategory category) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'lab_inventory',
      where: 'category = ? AND is_deleted = 0',
      whereArgs: [category.code],
      orderBy: 'item_name ASC',
    );
    return rows.map(LabInventory.fromMap).toList();
  }

  Future<LabInventory> insert(LabInventory item) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireLabManage(departmentId: item.departmentId);
    final db = await _dbHelper.database;
    await db.insert('lab_inventory', item.toMap());
    SyncService.instance.schedulePush(
      'lab_inventory',
      idColumn: 'id',
      idValue: item.id,
    );
    return item;
  }

  Future<void> update(LabInventory item) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireLabManage(departmentId: item.departmentId);
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc();
    final updated = item.copyWith(
      updatedAt: now,
      syncStatus: SyncStatus.pending,
    );
    await db.update(
      'lab_inventory',
      {...updated.toMap(), 'is_synced': 0},
      where: 'id = ?',
      whereArgs: [item.id],
    );
    SyncService.instance.schedulePush(
      'lab_inventory',
      idColumn: 'id',
      idValue: item.id,
    );
  }

  Future<void> softDelete(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = await _dbHelper.database;
    final deptRow = await db.query(
      'lab_inventory',
      columns: ['department_id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final departmentId =
        deptRow.isNotEmpty ? deptRow.first['department_id'] as String? : null;
    _requireLabManage(departmentId: departmentId);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'lab_inventory',
      {
        'is_deleted': 1,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    SyncService.instance.schedulePush(
      'lab_inventory',
      idColumn: 'id',
      idValue: id,
    );
  }

  Future<List<LabInventory>> getLowStockItems() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'lab_inventory',
      where: 'current_stock <= reorder_level AND is_deleted = 0',
      orderBy: 'current_stock ASC',
    );
    return rows.map(LabInventory.fromMap).toList();
  }

  Future<List<LabInventory>> getPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'lab_inventory',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(LabInventory.fromMap).toList();
  }
}
