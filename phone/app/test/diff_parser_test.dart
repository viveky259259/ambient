// Unit tests for the unified diff parser in lib/widgets/diff_view.dart.
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/widgets/diff_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses sample diff into 2 files with hunks and line numbers', () {
    final link = SampleLink(delay: Duration.zero);
    final files = parseUnifiedDiff(link.state.reviews.first.diff);

    expect(files, hasLength(2));

    final first = files[0];
    expect(first.path, 'Sources/AmbientCore/VoiceSync/VoiceWire.swift');
    expect(first.fileName, 'VoiceWire.swift');
    expect(first.folder, 'Sources/AmbientCore/VoiceSync');
    expect(first.added, 2);
    expect(first.removed, 1);
    expect(first.hunks, hasLength(1));
    expect(first.hunks.first.header, '@@ -41,9 +41,22 @@ enum VoiceFrame');
    expect(first.hunks.first.lines, hasLength(6));
    expect(first.hunks.first.lines[0].kind, DiffLineKind.context);
    expect(first.hunks.first.lines[0].newNumber, 41);
    expect(first.hunks.first.lines[2].kind, DiffLineKind.removed);
    expect(first.hunks.first.lines[2].text, '    case end');
    expect(first.hunks.first.lines[3].kind, DiffLineKind.added);
    expect(first.hunks.first.lines[3].text, '    case clipboard(ClipItem)');

    final second = files[1];
    expect(second.path, 'Sources/AmbientApp/ClipboardSync.swift');
    expect(second.fileName, 'ClipboardSync.swift');
    expect(second.folder, 'Sources/AmbientApp');
    expect(second.added, 3);
    expect(second.removed, 0);
  });

  test('handles empty, deleted, single-line hunk, and no-newline markers', () {
    expect(parseUnifiedDiff(''), isEmpty);
    expect(parseUnifiedDiff('   \n'), isEmpty);

    const deletedDiff = '''diff --git a/old.txt b/old.txt
--- a/old.txt
+++ /dev/null
@@ -1 +0,0 @@
-goodbye
\\ No newline at end of file
''';
    final files = parseUnifiedDiff(deletedDiff);
    expect(files, hasLength(1));
    expect(files.first.fileName, 'old.txt');
    expect(files.first.folder, '');
    expect(files.first.removed, 1);
    expect(files.first.added, 0);
    expect(files.first.hunks.first.lines, hasLength(1));
    expect(files.first.hunks.first.lines.first.oldNumber, 1);
  });
}
