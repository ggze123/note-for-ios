import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

part 'app_database.g.dart';

/// Shared UUID primary key and v2 sync metadata columns required on every table.
mixin SyncMetadataColumns on Table {
  TextColumn get id => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  IntColumn get syncVersion => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Hierarchical folder metadata for organizing notebooks.
class Folders extends Table with SyncMetadataColumns {
  TextColumn get name => text()();
  TextColumn get parentFolderId => text()
      .nullable()
      .references(Folders, #id, onDelete: KeyAction.cascade)();
  TextColumn get colorHex => text()();
}

/// Notebook metadata with cover styling and default page geometry.
class Notebooks extends Table with SyncMetadataColumns {
  TextColumn get folderId => text()
      .nullable()
      .references(Folders, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get coverStyle => text()();
  TextColumn get defaultPaperTemplate => text()();
  RealColumn get defaultPageWidthPt => real()();
  RealColumn get defaultPageHeightPt => real()();
}

/// Ordered page metadata belonging to a notebook.
class Pages extends Table with SyncMetadataColumns {
  TextColumn get notebookId =>
      text().references(Notebooks, #id, onDelete: KeyAction.cascade)();
  IntColumn get sortOrder => integer()();
  RealColumn get pageWidthPt => real()();
  RealColumn get pageHeightPt => real()();
  TextColumn get backgroundType => text()();
  TextColumn get templateType => text().nullable()();
  TextColumn get pdfAssetId => text().nullable()();
  IntColumn get pdfPageIndex => integer().nullable()();
}

/// Local SQLite database backed by Drift for library metadata and sync state.
@DriftDatabase(tables: [Folders, Notebooks, Pages])
class AppDatabase extends _$AppDatabase {
  /// Creates an [AppDatabase] using the provided Drift [QueryExecutor].
  AppDatabase(super.e);

  /// Creates an isolated in-memory database, intended for tests.
  AppDatabase.inMemory() : super(NativeDatabase.memory());

  /// Opens or creates a persistent database at [dbFile] on a background isolate.
  AppDatabase.openAt(File dbFile)
      : super(NativeDatabase.createInBackground(dbFile));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON;');
        },
      );
}
