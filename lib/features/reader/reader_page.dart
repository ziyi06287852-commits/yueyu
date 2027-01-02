import 'dart:async';
import 'dart:io';

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/app_settings.dart';
import '../../app/error_text.dart';
import '../../core/core.dart';
import '../settings/settings_sheet.dart';
import 'chapter_pairing.dart';

/// 阅读页。
///
/// * 只有一本书时按单栏阅读；
/// * 选了一本译文后进入对照：宽屏左右分栏、手机上下排列；
/// * 双语对照由段落识别 + 两阶段多对多 DP 对齐；对不上的段落标成「未配对」。
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.service,
    required this.store,
    required this.book,
    this.translationBook,
  });

  final LibraryService service;
  final LibraryStore store;
  final Book book;
  final Book? translationBook;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _percent = ValueNotifier<double>(0);

  BookDocument? _document;
  BookDocument? _translation;
  BilingualReading? _bilingual;
  bool _loading = true;
  String? _error;
  int _chapterIndex = 0;
  double _savedOffset = 0;
  bool _restoring = false;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    final offset = _currentOffsetFraction();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _percent.dispose();
    if (_document != null) {
      unawaited(_saveProgressAt(offset));
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final document = await widget.service.loadDocument(widget.book);
      if (document.chapters.isEmpty) {
        throw BookParseException('这本书没有可读的正文。');
      }
      BookDocument? translation;
      BilingualReading? bilingual;
      final translationBook = widget.translationBook;
      if (translationBook != null) {
        translation = await widget.service.loadDocument(translationBook);
        if (!mounted) return;
        final settings = AppSettingsScope.of(context);
        bilingual = await alignBilingualDocumentsAsync(
          source: document,
          target: translation,
          sourceLanguageHint: document.language ?? widget.book.language,
          targetLanguageHint: translation.language ?? translationBook.language,
          runtime: AlignmentRuntime(
            embedding: settings.embeddingConfig(),
            cache: EmbeddingCache(
              Directory(
                '${widget.store.rootDir.path}${Platform.pathSeparator}embedding_cache',
              ),
            ),
          ),
        );
      }
      final progress = await widget.store.loadProgress(widget.book.id);
      await widget.service.markOpened(widget.book.id);
      if (!mounted) return;
      final chapterIndex = progress == null
          ? 0
          : progress.chapterIndex
                .clamp(0, document.chapters.length - 1)
                .toInt();
      setState(() {
        _document = document;
        _translation = translation;
        _bilingual = bilingual;
        _chapterIndex = chapterIndex;
        _savedOffset = (progress?.chapterScrollOffset ?? 0)
            .clamp(0.0, 1.0)
            .toDouble();
        _loading = false;
        _error = null;
        _restoring = true;
      });
      _updatePercent();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _restoreOffset();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(error, fallback: '这本书打不开了，请稍后再试。');
      });
    }
  }

  void _restoreOffset() {
    if (!_scrollController.hasClients) {
      _restoring = false;
      _updatePercent();
      return;
    }
    final max = _scrollController.position.maxScrollExtent;
    final target = (_savedOffset * max).clamp(0.0, max).toDouble();
    _scrollController.jumpTo(target);
    _restoring = false;
    _updatePercent();
  }

  void _onScroll() {
    if (_restoring) return;
    _updatePercent();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) {
        unawaited(_saveProgressAt(_currentOffsetFraction()));
      }
    });
  }

  double _currentOffsetFraction() {
    if (!_scrollController.hasClients) return 0;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return 0;
    return (_scrollController.offset / max).clamp(0.0, 1.0).toDouble();
  }

  void _updatePercent() {
    final document = _document;
    if (document == null || document.chapters.isEmpty) return;
    final fraction = _currentOffsetFraction();
    final value = ((_chapterIndex + fraction) / document.chapters.length)
        .clamp(0.0, 1.0)
        .toDouble();
    if ((value - _percent.value).abs() > 0.0005) {
      _percent.value = value;
    }
  }

  Future<void> _saveProgressAt(double offset) async {
    if (_document == null) return;
    final progress = ReadingProgress(
      bookId: widget.book.id,
      chapterIndex: _chapterIndex,
      paragraphIndex: 0,
      chapterScrollOffset: offset.clamp(0.0, 1.0).toDouble(),
      updatedAt: DateTime.now(),
    );
    try {
      await widget.store.saveProgress(progress);
    } catch (_) {
      // 进度保存失败不打断阅读。
    }
  }

  void _goToChapter(int index) {
    final document = _document;
    if (document == null) return;
    if (index < 0 || index >= document.chapters.length) return;
    setState(() {
      _chapterIndex = index;
    });
    _saveTimer?.cancel();
    unawaited(_saveProgressAt(0));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _restoring = true;
      _scrollController.jumpTo(0);
      _restoring = false;
      _updatePercent();
    });
  }

  String? _translationTitleFor(int index) {
    final bilingual = _bilingual;
    if (bilingual != null) {
      return bilingual.targetTitleForSourceChapter(index);
    }
    final translation = _translation;
    if (translation == null ||
        index < 0 ||
        index >= translation.chapters.length) {
      return null;
    }
    return translation.chapters[index].title;
  }

  void _showChapters(BookDocument document) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            minChildSize: 0.3,
            maxChildSize: 0.9,
            builder: (context, scrollController) {
              return ListView.builder(
                controller: scrollController,
                itemCount: document.chapters.length,
                itemBuilder: (context, index) {
                  final selected = index == _chapterIndex;
                  return ListTile(
                    selected: selected,
                    leading: Text('${index + 1}'),
                    title: Text(
                      document.chapters[index].title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: selected ? const Icon(Icons.check) : null,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _goToChapter(index);
                    },
                  );
                },
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.book.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (document != null)
            IconButton(
              tooltip: '目录',
              icon: const Icon(Icons.list),
              onPressed: () => _showChapters(document),
            ),
          IconButton(
            tooltip: '阅读设置',
            icon: const Icon(Icons.text_fields),
            onPressed: () => showSettingsSheet(context),
          ),
        ],
      ),
      body: _buildBody(context),
      bottomNavigationBar: document == null
          ? null
          : _buildBottomBar(context, document.chapters.length),
    );
  }

  Widget _buildBody(BuildContext context) {
    final document = _document;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || document == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 12),
              Text(_error ?? '加载失败', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  _load();
                },
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final sourceChapter = document.chapters[_chapterIndex];
    final targetTitle = _translationTitleFor(_chapterIndex);
    final bilingual = _bilingual;
    final pairs = bilingual == null
        ? [
            for (final paragraph in sourceChapter.paragraphs)
              PairedParagraph(
                source: paragraph.text,
                sourceParagraphs: [paragraph],
              ),
          ]
        : bilingual.pairsForSourceChapter(_chapterIndex);
    final settings = AppSettingsScope.of(context).settings;
    final paired = widget.translationBook != null;
    final unpairedCount =
        bilingual?.unpairedCountForSourceChapter(_chapterIndex) ?? 0;
    final alignmentLabel = bilingual?.alignmentModeLabel ?? '本地多对多对齐';
    final fallbackHint = bilingual?.fallbackHint;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final theme = Theme.of(context);
        final textStyle = TextStyle(
          fontSize: settings.fontSize,
          height: settings.lineHeight,
          color: theme.colorScheme.onSurface,
        );
        final labelStyle = theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.5,
        );

        return Column(
          children: [
            if (paired && wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Row(
                  children: [
                    Expanded(child: Text('原文', style: labelStyle)),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Text(
                        unpairedCount > 0
                            ? '译文（$alignmentLabel · $unpairedCount 处未配对）'
                            : '译文（$alignmentLabel）',
                        style: labelStyle,
                      ),
                    ),
                  ],
                ),
              ),
            if (paired && !wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    unpairedCount > 0
                        ? '对照：$alignmentLabel · 本章有 $unpairedCount 处未配对'
                        : '对照：$alignmentLabel',
                    style: labelStyle,
                  ),
                ),
              ),
            if (paired && fallbackHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    fallbackHint,
                    style: labelStyle?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              ),
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                itemCount: pairs.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _buildChapterHeading(
                      context,
                      sourceChapter,
                      targetTitle,
                      wide: wide,
                      paired: paired,
                    );
                  }
                  final pair = pairs[index - 1];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: _buildPair(
                      context,
                      pair,
                      wide: wide,
                      paired: paired,
                      textStyle: textStyle,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildChapterHeading(
    BuildContext context,
    Chapter source,
    String? targetTitle, {
    required bool wide,
    required bool paired,
  }) {
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.headlineSmall?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w700,
    );
    if (paired && wide) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(source.title, style: titleStyle)),
            const SizedBox(width: 20),
            Expanded(child: Text(targetTitle ?? '（译文缺失）', style: titleStyle)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(source.title, style: titleStyle),
          if (paired) ...[
            const SizedBox(height: 4),
            Text(
              targetTitle ?? '（译文缺失）',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPair(
    BuildContext context,
    PairedParagraph pair, {
    required bool wide,
    required bool paired,
    required TextStyle textStyle,
  }) {
    final sourceBody = _buildPairSide(
      context,
      book: widget.book,
      paragraphs: pair.sourceParagraphs,
      fallbackText: pair.source ?? '（原文缺失）',
      textStyle: textStyle,
    );
    if (!paired) {
      return sourceBody;
    }
    final theme = Theme.of(context);
    final missingTarget = pair.target == null;
    final unpaired = pair.unpaired;
    final targetStyle = missingTarget
        ? textStyle.copyWith(color: theme.colorScheme.onSurfaceVariant)
        : textStyle;
    final badge = unpaired
        ? Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '未配对',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        : const SizedBox.shrink();
    final sourceWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [if (unpaired && pair.source == null) badge, sourceBody],
    );
    final targetWidget = Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: unpaired
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (unpaired) badge,
          _buildPairSide(
            context,
            book: widget.translationBook ?? widget.book,
            paragraphs: pair.targetParagraphs,
            fallbackText: pair.target ?? '（译文缺失）',
            textStyle: targetStyle,
          ),
        ],
      ),
    );
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: sourceWidget),
          const SizedBox(width: 20),
          Expanded(child: targetWidget),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [sourceWidget, const SizedBox(height: 6), targetWidget],
    );
  }

  Widget _buildPairSide(
    BuildContext context, {
    required Book book,
    required List<Paragraph> paragraphs,
    required String fallbackText,
    required TextStyle textStyle,
  }) {
    if (paragraphs.isEmpty) {
      return SelectableText(fallbackText, style: textStyle);
    }
    if (paragraphs.length == 1) {
      return _buildParagraphBody(
        context,
        book: book,
        paragraph: paragraphs.single,
        fallbackText: paragraphs.single.text,
        textStyle: textStyle,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < paragraphs.length; index++) ...[
          if (index > 0) const SizedBox(height: 6),
          _buildParagraphBody(
            context,
            book: book,
            paragraph: paragraphs[index],
            fallbackText: paragraphs[index].text,
            textStyle: textStyle,
          ),
        ],
      ],
    );
  }

  Widget _buildParagraphBody(
    BuildContext context, {
    required Book book,
    required Paragraph? paragraph,
    required String fallbackText,
    required TextStyle textStyle,
  }) {
    if (paragraph != null && paragraph.isImage) {
      return _ReaderImage(
        file: widget.service.localImageFile(book, paragraph),
        alt: paragraph.image?.alt,
      );
    }
    return SelectableText(fallbackText, style: textStyle);
  }

  Widget _buildBottomBar(BuildContext context, int chapterCount) {
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            TextButton.icon(
              onPressed: _chapterIndex > 0
                  ? () => _goToChapter(_chapterIndex - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
              label: const Text('上一章'),
            ),
            Expanded(
              child: ValueListenableBuilder<double>(
                valueListenable: _percent,
                builder: (context, value, _) => Text(
                  '${(value * 100).round()}%',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _chapterIndex < chapterCount - 1
                  ? () => _goToChapter(_chapterIndex + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
              label: const Text('下一章'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReaderImage extends StatelessWidget {
  const _ReaderImage({required this.file, this.alt});

  final File? file;
  final String? alt;

  @override
  Widget build(BuildContext context) {
    final imageFile = file;
    if (imageFile == null) {
      return _ImagePlaceholder(alt: alt);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: Image.file(
            imageFile,
            fit: BoxFit.contain,
            width: double.infinity,
            alignment: Alignment.center,
            errorBuilder: (context, error, stackTrace) {
              return _ImagePlaceholder(alt: alt);
            },
          ),
        ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({this.alt});

  final String? alt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = (alt == null || alt!.trim().isEmpty)
        ? '图片无法显示'
        : '图片无法显示（${alt!.trim()}）';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(
            Icons.broken_image_outlined,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
