// Unified diff parser and styled diff renderer with 28 px gutter.
import 'package:flutter/material.dart';

import '../app/theme.dart';

enum DiffLineKind { context, added, removed }

/// One line inside a [DiffHunk].
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldNumber,
    this.newNumber,
  });

  final DiffLineKind kind;
  final String text;
  final int? oldNumber;
  final int? newNumber;
}

/// One unified diff hunk starting with an `@@ ... @@` header.
class DiffHunk {
  const DiffHunk({
    required this.header,
    required this.oldStart,
    required this.newStart,
    required this.lines,
  });

  final String header;
  final int oldStart;
  final int newStart;
  final List<DiffLine> lines;
}

/// One file section parsed from a unified diff.
class DiffFile {
  const DiffFile({required this.path, required this.hunks, this.oldPath});

  final String path;
  final String? oldPath;
  final List<DiffHunk> hunks;

  int get added {
    var count = 0;
    for (final hunk in hunks) {
      for (final line in hunk.lines) {
        if (line.kind == DiffLineKind.added) count++;
      }
    }
    return count;
  }

  int get removed {
    var count = 0;
    for (final hunk in hunks) {
      for (final line in hunk.lines) {
        if (line.kind == DiffLineKind.removed) count++;
      }
    }
    return count;
  }

  String get fileName {
    final slash = path.lastIndexOf('/');
    return slash == -1 ? path : path.substring(slash + 1);
  }

  String get folder {
    final slash = path.lastIndexOf('/');
    return slash == -1 ? '' : path.substring(0, slash);
  }
}

/// Parses a unified diff string into [DiffFile]s and [DiffHunk]s.
List<DiffFile> parseUnifiedDiff(String diff) {
  if (diff.trim().isEmpty) {
    return const [];
  }
  return _UnifiedDiffParser().parse(diff);
}

class _UnifiedDiffParser {
  static final _gitHeader = RegExp(r'^diff --git a/(.+) b/(.+)$');
  static final _hunkHeader = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');

  final List<DiffFile> _files = [];
  String? _path;
  String? _oldPath;
  List<DiffHunk>? _hunks;
  String? _hunkTitle;
  int _oldStart = 0;
  int _newStart = 0;
  int _oldLine = 0;
  int _newLine = 0;
  List<DiffLine>? _lines;

  List<DiffFile> parse(String diff) {
    final rawLines = diff.replaceAll('\r\n', '\n').split('\n');
    if (rawLines.isNotEmpty && rawLines.last.isEmpty) {
      rawLines.removeLast();
    }
    for (final line in rawLines) {
      _consumeLine(line);
    }
    _flushFile();
    return List.unmodifiable(_files);
  }

  void _consumeLine(String line) {
    final gitMatch = _gitHeader.firstMatch(line);
    if (gitMatch != null) {
      _flushFile();
      _oldPath = gitMatch.group(1);
      _path = gitMatch.group(2);
      _hunks = [];
      return;
    }
    if (line.startsWith('--- ')) {
      _hunks ??= [];
      final raw = line.substring(4);
      if (raw != '/dev/null') {
        _oldPath = _stripPrefix(raw);
        _path ??= _oldPath;
      }
      return;
    }
    if (line.startsWith('+++ ')) {
      _hunks ??= [];
      final raw = line.substring(4);
      if (raw != '/dev/null') {
        _path = _stripPrefix(raw);
      } else {
        _path ??= _oldPath;
      }
      return;
    }
    final hunkMatch = _hunkHeader.firstMatch(line);
    if (hunkMatch != null) {
      _startHunk(line, hunkMatch);
      return;
    }
    if (_lines == null || line.startsWith(r'\')) {
      return;
    }
    _appendBodyLine(line);
  }

  void _startHunk(String header, RegExpMatch match) {
    _flushHunk();
    _path ??= 'diff';
    _hunks ??= [];
    _hunkTitle = header;
    _oldStart = int.parse(match.group(1)!);
    _newStart = int.parse(match.group(2)!);
    _oldLine = _oldStart;
    _newLine = _newStart;
    _lines = [];
  }

  void _appendBodyLine(String line) {
    final lines = _lines!;
    if (line.startsWith('+')) {
      lines.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: line.substring(1),
          newNumber: _newLine++,
        ),
      );
    } else if (line.startsWith('-')) {
      lines.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: line.substring(1),
          oldNumber: _oldLine++,
        ),
      );
    } else {
      lines.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: line.startsWith(' ') ? line.substring(1) : line,
          oldNumber: _oldLine++,
          newNumber: _newLine++,
        ),
      );
    }
  }

  void _flushHunk() {
    if (_hunkTitle != null && _lines != null && _hunks != null) {
      _hunks!.add(
        DiffHunk(
          header: _hunkTitle!,
          oldStart: _oldStart,
          newStart: _newStart,
          lines: List.unmodifiable(_lines!),
        ),
      );
    }
    _hunkTitle = null;
    _lines = null;
  }

  void _flushFile() {
    _flushHunk();
    if (_path != null && _hunks != null) {
      _files.add(
        DiffFile(
          path: _path!,
          oldPath: _oldPath,
          hunks: List.unmodifiable(_hunks!),
        ),
      );
    }
    _path = null;
    _oldPath = null;
    _hunks = null;
  }

  String _stripPrefix(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('a/') || trimmed.startsWith('b/')) {
      return trimmed.substring(2);
    }
    return trimmed;
  }
}

/// Renders one [DiffFile]'s hunks and lines with a 28 px gutter.
class DiffFileView extends StatelessWidget {
  const DiffFileView({
    super.key,
    required this.file,
    this.showFileHeader = false,
  });

  final DiffFile file;
  final bool showFileHeader;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showFileHeader) _FileHeaderBar(file: file),
        for (final hunk in file.hunks) _HunkBlock(hunk: hunk),
      ],
    );
  }
}

/// Renders an entire unified diff (all parsed files), suitable for inline web view.
class DiffView extends StatelessWidget {
  const DiffView({
    super.key,
    required this.diff,
    this.diffCut = false,
    this.showFileHeaders = true,
  });

  final String diff;
  final bool diffCut;
  final bool showFileHeaders;

  @override
  Widget build(BuildContext context) {
    final files = parseUnifiedDiff(diff);
    if (files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text('No diff available.', style: AmbientType.meta()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < files.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          DiffFileView(file: files[i], showFileHeader: showFileHeaders),
        ],
        if (diffCut)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Diff truncated at 256 KB. Open on Mac for the full diff.',
              style: AmbientType.meta(),
            ),
          ),
      ],
    );
  }
}

class _FileHeaderBar extends StatelessWidget {
  const _FileHeaderBar({required this.file});

  final DiffFile file;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        color: AmbientColors.ground,
        border: Border(bottom: BorderSide(color: AmbientColors.rule)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              file.path,
              overflow: TextOverflow.ellipsis,
              style: AmbientType.mono(
                size: 12.5,
                fontWeight: FontWeight.w600,
                color: AmbientColors.ink,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '+${file.added}',
            style: AmbientType.mono(
              size: 12,
              fontWeight: FontWeight.w600,
              color: AmbientColors.done,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '−${file.removed}',
            style: AmbientType.mono(
              size: 12,
              fontWeight: FontWeight.w600,
              color: AmbientColors.error,
            ),
          ),
        ],
      ),
    );
  }
}

class _HunkBlock extends StatelessWidget {
  const _HunkBlock({required this.hunk});

  final DiffHunk hunk;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: double.infinity,
          color: AmbientColors.wash,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            hunk.header,
            style: AmbientType.mono(
              size: 12,
              height: 18 / 12,
              color: AmbientColors.inkMuted,
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final minWidth = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : 0.0;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: minWidth),
                child: IntrinsicWidth(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final line in hunk.lines) _DiffLineRow(line: line),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  const _DiffLineRow({required this.line});

  final DiffLine line;

  @override
  Widget build(BuildContext context) {
    final Color background;
    final Color textColor;
    final String gutterText;

    switch (line.kind) {
      case DiffLineKind.added:
        background = AmbientColors.diffAddedBg;
        textColor = AmbientColors.diffAddedText;
        gutterText = '+';
      case DiffLineKind.removed:
        background = AmbientColors.diffRemovedBg;
        textColor = AmbientColors.diffRemovedText;
        gutterText = '−';
      case DiffLineKind.context:
        background = AmbientColors.ground;
        textColor = AmbientColors.ink;
        gutterText = '${line.newNumber ?? line.oldNumber ?? ''}';
    }

    return Container(
      color: background,
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: AmbientMetrics.diffGutterWidth,
            child: Text(
              gutterText,
              textAlign: TextAlign.right,
              style: AmbientType.diffLine(color: AmbientColors.diffGutter),
            ),
          ),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text(
              line.text,
              style: AmbientType.diffLine(color: textColor),
            ),
          ),
        ],
      ),
    );
  }
}
