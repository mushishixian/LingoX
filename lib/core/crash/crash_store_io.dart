import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'crash_reporter_constants.dart';
import 'crash_store_common.dart';

/// Opens the file-backed crash inbox in `<dataDirectory>/crashes`.
/// Returns null when the directory cannot be created.
CrashStore? openCrashStore(String dataDirectory) {
  try {
    final dir = Directory(p.join(dataDirectory, 'crashes'));
    dir.createSync(recursive: true);
    return _IoCrashStore(dir);
  } catch (_) {
    return null;
  }
}

class _IoCrashStore implements CrashStore {
  _IoCrashStore(this.dir);

  final Directory dir;
  String? _memoryInstallId;

  static const _installIdFile = 'install_id';
  static const _breadcrumbsFile = 'breadcrumbs.json';

  File _file(String name) => File(p.join(dir.path, name));

  @override
  String installId() {
    try {
      final file = _file(_installIdFile);
      if (file.existsSync()) {
        final value = file.readAsStringSync().trim();
        if (RegExp(r'^[a-f0-9]{32}$').hasMatch(value)) return value;
      }
      final generated = _generateInstallId();
      final tmp = _file('$_installIdFile.tmp');
      tmp.writeAsStringSync(generated, flush: true);
      tmp.renameSync(file.path);
      return generated;
    } catch (_) {
      return _memoryInstallId ??= _generateInstallId();
    }
  }

  @override
  List<String> pendingIds() {
    try {
      final entries = <({String path, DateTime modified})>[];
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.endsWith('.json')) continue;
        if (name == _breadcrumbsFile) continue;
        if (name.endsWith('.breadcrumbs.json')) continue;
        try {
          entries.add((path: entity.path, modified: entity.statSync().modified));
        } catch (_) {}
      }
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      return [for (final e in entries) e.path];
    } catch (_) {
      return const [];
    }
  }

  @override
  PendingCrash? readPending(String id) {
    final file = File(id);
    if (!file.existsSync()) return null;
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map) {
        data = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      data = null;
    }
    return PendingCrash(
      id: id,
      data: data,
      breadcrumbs: data == null ? null : _readBreadcrumbsFor(file),
    );
  }

  List<Map<String, dynamic>>? _readBreadcrumbsFor(File report) {
    final sibling = _siblingFile(report, '.breadcrumbs.json');
    if (!sibling.existsSync()) return null;
    try {
      final decoded = jsonDecode(sibling.readAsStringSync());
      if (decoded is! List) return null;
      return [
        for (final item in decoded)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return null;
    }
  }

  File _siblingFile(File report, String suffix) {
    final name = p.basenameWithoutExtension(report.path);
    return File(p.join(p.dirname(report.path), '$name$suffix'));
  }

  @override
  void writeReportSync(Map<String, dynamic> report) {
    final rawId = report['reportId']?.toString() ?? '';
    final safeId = rawId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final id = safeId.isEmpty
        ? '${DateTime.now().microsecondsSinceEpoch}'
        : safeId;
    final target = _file('dart_$id.json');
    _writeAtomicSync(target, jsonEncode(report));
    _prune();
  }

  @override
  void deletePending(String id) {
    try {
      final file = File(id);
      if (file.existsSync()) file.deleteSync();
      for (final suffix in const ['.breadcrumbs.json', '.maps']) {
        final sibling = _siblingFile(file, suffix);
        if (sibling.existsSync()) sibling.deleteSync();
      }
    } catch (_) {}
  }

  @override
  void clear() {
    try {
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name == _installIdFile) continue;
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  void writeBreadcrumbsSync(List<Map<String, dynamic>> breadcrumbs) {
    try {
      _writeAtomicSync(_file(_breadcrumbsFile), jsonEncode(breadcrumbs));
    } catch (_) {}
  }

  void _writeAtomicSync(File target, String contents) {
    final tmp = File('${target.path}.tmp');
    tmp.writeAsStringSync(contents, flush: true);
    if (target.existsSync()) target.deleteSync();
    tmp.renameSync(target.path);
  }

  void _prune() {
    try {
      final ids = pendingIds();
      if (ids.length <= kCrashReportMaxPending) return;
      for (final id in ids.take(ids.length - kCrashReportMaxPending)) {
        deletePending(id);
      }
    } catch (_) {}
  }

  String _generateInstallId() {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
