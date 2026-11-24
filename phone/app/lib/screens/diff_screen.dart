// 03 Diff: per-file unified diff screen with hunk headers and next-file pill.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
import '../widgets/diff_view.dart';
import '../widgets/notch_pill.dart';

/// Full-screen phone diff viewer (artboard 03 Diff).
class DiffScreen extends StatefulWidget {
  const DiffScreen({
    super.key,
    required this.link,
    required this.review,
    this.initialFileIndex = 0,
  });

  final ReviewLink link;
  final Review review;
  final int initialFileIndex;

  @override
  State<DiffScreen> createState() => _DiffScreenState();
}

class _DiffScreenState extends State<DiffScreen> {
  late final List<DiffFile> _files;
  late int _index;

  @override
  void initState() {
    super.initState();
    _files = parseUnifiedDiff(widget.review.diff);
    if (_files.isEmpty) {
      _index = 0;
    } else {
      _index = widget.initialFileIndex.clamp(0, _files.length - 1);
    }
  }

  void _goNextFile() {
    if (_files.length <= 1) return;
    setState(() {
      _index = (_index + 1) % _files.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentFile = _files.isNotEmpty ? _files[_index] : null;
    final nextFile = _files.length > 1
        ? _files[(_index + 1) % _files.length]
        : null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AmbientColors.ground,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: 12, bottom: 24),
                  children: [
                    Center(child: NotchPill(link: widget.link)),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AmbientMetrics.phonePadding,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Semantics(
                          button: true,
                          label: 'Back to ${widget.review.title}',
                          child: InkWell(
                            onTap: () => Navigator.of(context).maybePop(),
                            borderRadius: BorderRadius.circular(8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: AmbientMetrics.minTapTarget,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                widthFactor: 1,
                                child: Text(
                                  '‹ ${widget.review.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AmbientType.meta(
                                    color: AmbientColors.inkMuted,
                                  ).copyWith(fontSize: 15),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (currentFile == null)
                      Padding(
                        padding: const EdgeInsets.all(
                          AmbientMetrics.phonePadding,
                        ),
                        child: Text(
                          'No diff available.',
                          style: AmbientType.body(
                            color: AmbientColors.inkMuted,
                          ),
                        ),
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AmbientMetrics.phonePadding,
                          4,
                          AmbientMetrics.phonePadding,
                          16,
                        ),
                        child: _DiffHeader(file: currentFile),
                      ),
                      const Divider(height: 1),
                      DiffFileView(file: currentFile, showFileHeader: false),
                      if (widget.review.diffCut)
                        Padding(
                          padding: const EdgeInsets.all(
                            AmbientMetrics.phonePadding,
                          ),
                          child: Text(
                            'Diff truncated at 256 KB. Open on Mac for the full diff.',
                            style: AmbientType.meta(),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (_files.isNotEmpty)
                _DiffBottomBar(
                  currentIndex: _index,
                  totalFiles: _files.length,
                  nextFileName: nextFile?.fileName,
                  onNextFile: nextFile != null ? _goNextFile : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiffHeader extends StatelessWidget {
  const _DiffHeader({required this.file});

  final DiffFile file;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(file.fileName, style: AmbientType.screenTitle()),
        if (file.folder.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            file.folder,
            style: AmbientType.mono(size: 12.5, color: AmbientColors.inkMuted),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              '+${file.added}',
              style: AmbientType.mono(
                size: 13,
                fontWeight: FontWeight.w600,
                color: AmbientColors.done,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '−${file.removed}',
              style: AmbientType.mono(
                size: 13,
                fontWeight: FontWeight.w600,
                color: AmbientColors.error,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DiffBottomBar extends StatelessWidget {
  const _DiffBottomBar({
    required this.currentIndex,
    required this.totalFiles,
    required this.nextFileName,
    required this.onNextFile,
  });

  final int currentIndex;
  final int totalFiles;
  final String? nextFileName;
  final VoidCallback? onNextFile;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AmbientColors.ground,
        border: Border(top: BorderSide(color: AmbientColors.rule)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AmbientMetrics.phonePadding,
        vertical: 10,
      ),
      child: Row(
        children: [
          Text(
            'File ${currentIndex + 1} of $totalFiles',
            style: AmbientType.meta(color: AmbientColors.inkMuted)
                .copyWith(fontWeight: FontWeight.w500),
          ),
          const SizedBox(width: 12),
          if (onNextFile != null && nextFileName != null)
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Semantics(
                  button: true,
                  label: 'Next file: $nextFileName',
                  child: FilledButton(
                    onPressed: onNextFile,
                    style: FilledButton.styleFrom(
                      backgroundColor: AmbientColors.ink,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, AmbientMetrics.minTapTarget),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          AmbientMetrics.radiusPill,
                        ),
                      ),
                    ),
                    child: Text(
                      '$nextFileName →',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
