import 'dart:io';

import 'package:file_selector/file_selector.dart';
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/error_text.dart';
import '../../core/core.dart';
import '../../core/library/folder_import.dart';
import '../reader/reader_page.dart';
import '../settings/settings_sheet.dart';
import 'folder_picker.dart';

/// 书架：导入 EPUB/TXT、扫描文件夹、打开阅读、选择另一本书做对照、删除。
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.service,
    required this.store,
    this.folderPicker,
  });

  final LibraryService service;
  final LibraryStore store;
  final FolderPicker? folderPicker;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<Book> _books = const [];
  Map<String, ReadingProgress> _progress = const {};
  bool _loading = true;
  bool _importing = false;
  String? _loadError;
  String _progressLabel = '导入中…';

  FolderPicker get _folderPicker =>
      widget.folderPicker ?? createDefaultFolderPicker();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final books = await widget.service.listBooks();
      final progress = await widget.store.loadAllProgress();
      books.sort((a, b) {
        final aTime = a.lastOpenedAt ?? a.addedAt;
        final bTime = b.lastOpenedAt ?? b.addedAt;
        return bTime.compareTo(aTime);
      });
      if (!mounted) return;
      setState(() {
        _books = books;
        _progress = progress;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = describeError(error, fallback: '书架数据读取失败，请检查存储空间。');
      });
    }
  }

  Future<void> _importBook() async {
    if (_importing) return;
    XFile? picked;
    try {
      picked = await openFile(
        acceptedTypeGroups: <XTypeGroup>[
          XTypeGroup(label: 'EPUB 或 TXT', extensions: <String>['epub', 'txt']),
        ],
      );
    } catch (_) {
      if (!mounted) return;
      _showMessage('打不开文件选择器，请稍后再试。');
      return;
    }
    if (picked == null) return;
    try {
      final size = await File(picked.path).length();
      if (size > kLargeBookBytes) {
        final accepted = await _confirmLargeFile(
          fileName: picked.name,
          sizeBytes: size,
        );
        if (accepted != true) return;
      }
    } catch (_) {
      // 读不到大小时仍尝试导入，失败时再给人话提示。
    }
    setState(() {
      _importing = true;
      _progressLabel = '导入中…';
    });
    try {
      final book = await widget.service.importFile(picked.path);
      await _reload();
      if (!mounted) return;
      _showMessage('已导入《${book.title}》');
    } catch (error) {
      if (!mounted) return;
      _showMessage(describeError(error, fallback: '导入失败，请换一个文件试试。'));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _scanFolder() async {
    if (_importing) return;
    PickedBookFolder? folder;
    try {
      folder = await _folderPicker.pickFolder();
    } catch (error) {
      if (!mounted) return;
      _showMessage(describeError(error, fallback: '打不开文件夹选择器，请稍后再试。'));
      return;
    }
    if (folder == null) return;

    setState(() {
      _importing = true;
      _progressLabel = '正在扫描文件夹…';
    });

    try {
      final files = await _folderPicker.listBookFiles(folder);
      if (!mounted) return;
      if (files.isEmpty) {
        _showMessage('这个文件夹里没有找到 TXT 或 EPUB。');
        return;
      }

      setState(() => _progressLabel = '找到 ${files.length} 本，开始导入…');
      final importer = FolderImportService(library: widget.service);
      final summary = await importer.importScannedFiles(
        files: files,
        confirmLargeFile: (file) async {
          if (!mounted) return false;
          final accepted = await _confirmLargeFile(
            fileName: file.displayName,
            sizeBytes: file.sizeBytes,
          );
          return accepted == true;
        },
        materialize: _folderPicker.materialize,
        release: _folderPicker.release,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _progressLabel = progress.label);
        },
      );
      await _reload();
      if (!mounted) return;
      await _showBatchSummary(summary);
    } catch (error) {
      if (!mounted) return;
      _showMessage(describeError(error, fallback: '扫描文件夹失败，请稍后再试。'));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<bool?> _confirmLargeFile({
    required String fileName,
    required int sizeBytes,
  }) {
    final sizeText = sizeBytes > 0 ? formatMegabytes(sizeBytes) : '较大';
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('这本书很大，导入可能较慢'),
        content: Text('《$fileName》大约 $sizeText，超过 50 MB。要导入这本书吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('跳过'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
  }

  Future<void> _showBatchSummary(BatchImportSummary summary) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('扫描完成'),
        content: SingleChildScrollView(child: Text(summary.toChineseSummary())),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _openReader(Book book, {Book? translationBook}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(
          service: widget.service,
          store: widget.store,
          book: book,
          translationBook: translationBook,
        ),
      ),
    );
    if (!mounted) return;
    // 等返回动画结束、阅读页把进度写入磁盘后再刷新书架。
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    await _reload();
  }

  Future<void> _openCompare(Book book) async {
    final others = _books.where((item) => item.id != book.id).toList();
    if (others.isEmpty) {
      _showMessage('先导入另一本书作为译文，再开始对照。');
      return;
    }
    final chosen = await showModalBottomSheet<Book>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text(
                  '选择译文',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final other in others)
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: Text(
                    other.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${other.chapterCount} 章 · ${other.paragraphCount} 段',
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(other),
                ),
            ],
          ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    await _openReader(book, translationBook: chosen);
  }

  Future<void> _deleteBook(Book book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除《${book.title}》？'),
        content: const Text('会同时删除这本书的进度和本地文件，不能撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.service.removeBook(book);
      await _reload();
      if (mounted) _showMessage('已删除');
    } catch (error) {
      if (mounted) {
        _showMessage(describeError(error, fallback: '删除失败，请稍后再试。'));
      }
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  double _percentOf(Book book) {
    final progress = _progress[book.id];
    if (progress == null) return 0;
    final chapters = book.chapterCount <= 0 ? 1 : book.chapterCount;
    final value =
        (progress.chapterIndex + progress.chapterScrollOffset) / chapters;
    return value.clamp(0.0, 1.0).toDouble();
  }

  String _initialOf(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return '书';
    return String.fromCharCode(trimmed.runes.first);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('书架'),
        actions: [
          IconButton(
            tooltip: '扫描文件夹',
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: _importing ? null : _scanFolder,
          ),
          IconButton(
            tooltip: '阅读设置',
            icon: const Icon(Icons.text_fields),
            onPressed: () => showSettingsSheet(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _importBook,
        icon: _importing
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.add),
        label: Text(_importing ? '导入中…' : '导入书籍'),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 12),
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _reload, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (_books.isEmpty) {
      return _EmptyLibrary(
        onImport: _importing ? null : _importBook,
        onScanFolder: _importing ? null : _scanFolder,
        importing: _importing,
        progressLabel: _progressLabel,
      );
    }
    return Column(
      children: [
        if (_importing)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_progressLabel),
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                ],
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _reload,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              itemCount: _books.length,
              itemBuilder: (context, index) => _buildBookTile(_books[index]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBookTile(Book book) {
    final theme = Theme.of(context);
    final percent = _percentOf(book);
    final percentLabel = '${(percent * 100).round()}%';
    final metaParts = <String>[
      book.format == SourceFormat.epub ? 'EPUB' : 'TXT',
      '${book.chapterCount} 章',
      '${book.paragraphCount} 段',
    ];
    final author = book.author?.trim();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        leading: CircleAvatar(
          child: Text(
            _initialOf(book.title),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                <String>[
                  if (author != null && author.isNotEmpty) author,
                  ...metaParts,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: percent,
                      minHeight: 4,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(percentLabel, style: theme.textTheme.labelSmall),
                ],
              ),
            ],
          ),
        ),
        trailing: PopupMenuButton<String>(
          tooltip: '更多操作',
          onSelected: (value) {
            if (value == 'compare') {
              _openCompare(book);
            } else if (value == 'delete') {
              _deleteBook(book);
            }
          },
          itemBuilder: (context) => const <PopupMenuEntry<String>>[
            PopupMenuItem<String>(value: 'compare', child: Text('对照阅读（选另一本）')),
            PopupMenuItem<String>(value: 'delete', child: Text('删除')),
          ],
        ),
        onTap: () => _openReader(book),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({
    this.onImport,
    this.onScanFolder,
    this.importing = false,
    this.progressLabel = '导入中…',
  });

  final VoidCallback? onImport;
  final VoidCallback? onScanFolder;
  final bool importing;
  final String progressLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: 64,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text('书架还是空的', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              importing ? progressLabel : '导入 EPUB 或 TXT，开始阅读。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.add),
              label: const Text('导入书籍'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onScanFolder,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('扫描文件夹'),
            ),
          ],
        ),
      ),
    );
  }
}
