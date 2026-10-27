import '../../db/local_db.dart';

abstract class SuppliersRepository {
  Future<List<Map<String, dynamic>>> getAllSuppliers({
    bool includeInactive = true,
  });
  Future<List<Map<String, dynamic>>> searchSuppliers(
    String query, {
    bool onlyActive = true,
  });
  Future<Map<String, dynamic>?> getSupplierById(String id);
  Future<String> insertSupplierLocal(Map<String, dynamic> supplier);
  Future<int> updateSupplierLocal(String id, Map<String, dynamic> updates);
  Future<int> deactivateSupplier(String id);
  Future<int> reactivateSupplier(String id);
}

class LocalSuppliersRepository implements SuppliersRepository {
  @override
  Future<List<Map<String, dynamic>>> getAllSuppliers({
    bool includeInactive = true,
  }) =>
      LocalDatabase.instance.getAllSuppliers(includeInactive: includeInactive);

  @override
  Future<List<Map<String, dynamic>>> searchSuppliers(
    String query, {
    bool onlyActive = true,
  }) => LocalDatabase.instance.searchSuppliers(query, onlyActive: onlyActive);

  @override
  Future<Map<String, dynamic>?> getSupplierById(String id) =>
      LocalDatabase.instance.getSupplierById(id);

  @override
  Future<String> insertSupplierLocal(Map<String, dynamic> supplier) =>
      LocalDatabase.instance.insertSupplierLocal(supplier);

  @override
  Future<int> updateSupplierLocal(String id, Map<String, dynamic> updates) =>
      LocalDatabase.instance.updateSupplierLocal(id, updates);

  @override
  Future<int> deactivateSupplier(String id) =>
      LocalDatabase.instance.deactivateSupplier(id);

  @override
  Future<int> reactivateSupplier(String id) =>
      LocalDatabase.instance.reactivateSupplier(id);
}
