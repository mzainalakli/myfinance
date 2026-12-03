import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app_config.dart';

part 'database.g.dart';

enum TxType { income, expense }

/// Arah piutang/hutang. [lent] = piutang (orang itu berutang kepada saya); [borrowed] = hutang (saya berutang).
enum DebtDirection { lent, borrowed }

@TableIndex(name: 'idx_tx_occurred', columns: {#occurredAt})
@TableIndex(name: 'idx_tx_category', columns: {#categoryId})
// Nomor faktur unik (NULL boleh banyak): satu faktur tidak bisa tercatat dua kali.
@TableIndex(name: 'idx_tx_nomor_faktur', columns: {#invoiceNo}, unique: true)
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get type => textEnum<TxType>()();

  /// Satuan terkecil (sen). Jangan pernah double.
  IntColumn get amountMinor => integer()();
  TextColumn get currencyCode => text().withLength(min: 3, max: 3)();
  IntColumn get categoryId => integer().references(Categories, #id)();
  TextColumn get note => text().withDefault(const Constant(''))();

  /// UTC epoch milidetik.
  IntColumn get occurredAt => integer()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  /// Nomor faktur elektronik Taiwan (mis. HB35094463), NULL untuk catatan biasa.
  TextColumn get invoiceNo => text().named('nomor_faktur').nullable()();

  /// Transaksi yang lahir dari piutang/hutang (kas ikut berubah). Dihapus otomatis bersama catatannya.
  IntColumn get debtId => integer().nullable().references(Debts, #id, onDelete: KeyAction.cascade)();

  /// Transaksi dari satu pengembalian. Dihapus otomatis bersama pengembaliannya.
  IntColumn get debtPaymentId => integer().nullable().references(DebtPayments, #id, onDelete: KeyAction.cascade)();
}

class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 40)();
  TextColumn get icon => text()();
  IntColumn get color => integer()();
  TextColumn get type => textEnum<TxType>()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
}

class Templates extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  IntColumn get amountMinor => integer()();
  TextColumn get currencyCode => text().withLength(min: 3, max: 3)();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Ingatan lokal "penjual (NPWP 8 digit) biasanya masuk kategori apa". QR faktur tidak memuat nama toko.
@DataClassName('Seller')
class Sellers extends Table {
  @override
  String get tableName => 'penjual';
  TextColumn get npwp => text().withLength(min: 8, max: 8)();
  TextColumn get name => text().named('nama').nullable()();
  IntColumn get categoryId => integer().named('kategori_id').references(Categories, #id)();
  IntColumn get lastUsed => integer().named('terakhir_dipakai')();
  @override
  Set<Column> get primaryKey => {npwp};
}

/// Orang yang punya piutang/hutang. Satu orang bisa punya banyak catatan.
class Persons extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 40)();
  IntColumn get createdAt => integer()();
}

/// Satu catatan piutang/hutang. Sisa = [amountMinor] dikurangi total [DebtPayments].
class Debts extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get personId => integer().references(Persons, #id, onDelete: KeyAction.cascade)();
  TextColumn get direction => textEnum<DebtDirection>()();

  /// Satuan terkecil (sen). Jangan pernah double.
  IntColumn get amountMinor => integer()();
  TextColumn get currencyCode => text().withLength(min: 3, max: 3)();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get createdAt => integer()();

  /// Kapan diingatkan, UTC epoch milidetik. Null = tanpa pengingat.
  IntColumn get remindAt => integer().nullable()();
}

/// Pengembalian (sebagian atau penuh) untuk satu catatan piutang/hutang.
class DebtPayments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get debtId => integer().references(Debts, #id, onDelete: KeyAction.cascade)();
  IntColumn get amountMinor => integer()();

  /// UTC epoch milidetik.
  IntColumn get paidAt => integer()();
  TextColumn get note => text().withDefault(const Constant(''))();
}

@DriftDatabase(tables: [Transactions, Categories, Templates, Sellers, Persons, Debts, DebtPayments])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// Naikkan angka ini dan tambah langkah di [onUpgrade] untuk setiap perubahan skema.
  static const int currentVersion = 4;

  @override
  int get schemaVersion => currentVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _seedCategories();
    },
    onUpgrade: (m, from, to) async {
      // Langkah bertingkat berurutan; tidak pernah menghapus data.
      if (from < 2) {
        // v2: faktur elektronik (nomor faktur unik + ingatan penjual).
        await m.addColumn(transactions, transactions.invoiceNo);
        await m.createIndex(idxTxNomorFaktur);
        await m.createTable(sellers);
      }
      // v3: piutang/hutang per orang (tabel baru saja; data lama tidak disentuh).
      if (from < 3) {
        await m.createTable(persons);
        await m.createTable(debts);
        await m.createTable(debtPayments);
      }
      // v4: transaksi bisa terhubung ke piutang/hutang (kolom baru, NULL untuk catatan biasa).
      if (from < 4) {
        await m.addColumn(transactions, transactions.debtId);
        await m.addColumn(transactions, transactions.debtPaymentId);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _seedCategories() async {
    var i = 0;
    Future<void> add(String name, String icon, int color, TxType t) async {
      await into(categories)
          .insert(CategoriesCompanion.insert(name: name, icon: icon, color: color, type: t, sortOrder: Value(i++)));
    }

    const x = TxType.expense;
    const m = TxType.income;
    await add('Makan & Minum', 'restaurant', 0xFFEF6C00, x);
    await add('Transportasi', 'bus', 0xFF1E88E5, x);
    await add('Belanja', 'bag', 0xFF8E24AA, x);
    await add('Tagihan', 'bill', 0xFF546E7A, x);
    await add('Kesehatan', 'health', 0xFFE53935, x);
    await add('Hiburan', 'movie', 0xFFD81B60, x);
    await add('Pendidikan', 'school', 0xFF3949AB, x);
    await add('Lainnya', 'more', 0xFF6D4C41, x);
    i = 0;
    await add('Gaji', 'salary', 0xFF43A047, m);
    await add('Bonus', 'bonus', 0xFFFBC02D, m);
    await add('Hadiah', 'gift', 0xFFD81B60, m);
    await add('Usaha', 'shop', 0xFF00897B, m);
    await add('Lainnya', 'more', 0xFF6D4C41, m);
  }

  /// Dipanggil saat aplikasi kembali aktif: tulisan dari popup (isolate/engine lain,
  /// koneksi lain ke file yang sama) tidak otomatis memicu stream di sini.
  void refreshAll() => notifyUpdates({
    const TableUpdate('transactions'),
    const TableUpdate('categories'),
    const TableUpdate('templates'),
    const TableUpdate('penjual'),
    const TableUpdate('persons'),
    const TableUpdate('debts'),
    const TableUpdate('debt_payments'),
  });
}

/// Satu file DB dipakai bersama aplikasi utama dan popup. WAL + busy_timeout agar
/// dua koneksi (dua engine Flutter dalam satu proses) tidak saling mengunci.
QueryExecutor openAppConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, AppConfig.dbFileName));
    return NativeDatabase(
      file,
      setup: (db) {
        db.execute('PRAGMA journal_mode = WAL');
        db.execute('PRAGMA busy_timeout = 5000');
        db.execute('PRAGMA synchronous = NORMAL');
      },
    );
  });
}
