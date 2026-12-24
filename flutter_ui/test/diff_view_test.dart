import 'package:cgit_flutter/diff_view.dart';
import 'package:cgit_flutter/git_text.dart';
import 'package:cgit_flutter/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Widget tests for the diff pane. They cover the one interaction that can
/// corrupt the index if it is wrong: which lines a click actually stages.
const hunk = '@@ -1,3 +1,4 @@ fn main\n a\n-b\n+B\n+c\n d\n';

Widget _host(Widget child) => MaterialApp(
      home: Theming(palette: Palette.dark, child: child),
    );

void main() {
  testWidgets(
      'long lines scroll together and wrapping preserves picked changes',
      (tester) async {
    final long = 'value_${'abcdef' * 60}';
    final patchText = '@@ -1 +1 @@\n-$long\n+${long}new\n';
    String? applied;
    await tester.pumpWidget(_host(DiffPane(
        hunks: [patchText],
        mode: DiffMode.split,
        onApply: (p, _) => applied = p)));
    final left = find.text(long, findRichText: true);
    final before = tester.getRect(left);
    expect(before.height, lessThan(30));
    final right = find.text('${long}new', findRichText: true);
    final beforeRight = tester.getRect(right);
    final gutter = tester.getRect(find.text('1').first);
    tester.binding.handlePointerEvent(PointerScrollEvent(
        position: Offset(100, before.top + 5),
        scrollDelta: const Offset(100, 0)));
    await tester.pump();
    expect(tester.getRect(left).left, before.left - 100);
    expect(tester.getRect(right).left, beforeRight.left - 100);
    expect(tester.getRect(find.text('1').first), gutter);
    await tester.tap(find.text('1').first);
    await tester.pump();
    await tester.tap(find.text('自动换行：关'));
    await tester.pump();
    expect(tester.getRect(left).height, greaterThan(before.height));
    await tester.tap(find.text('自动换行：开'));
    await tester.pump();
    await tester.tap(find.text('暂存选中行'));
    expect(applied, patchText.replaceFirst('@@ -1 +1 @@', '@@ -1,1 +1,1 @@'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Go syntax is coloured in split and unified views',
      (tester) async {
    for (final mode in DiffMode.values) {
      await tester.pumpWidget(_host(DiffPane(
        file: 'main.go',
        hunks: const [
          '@@ -1 +1 @@\n-var old = "before"\n+var next = "after"\n'
        ],
        mode: mode,
      )));
      final spans = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.textSpan)
          .whereType<TextSpan>();
      final colours = <Color>{};
      void collect(InlineSpan span) {
        if (span is TextSpan) {
          if (span.style?.color case final color?) colours.add(color);
          for (final child in span.children ?? <InlineSpan>[]) {
            collect(child);
          }
        }
      }

      for (final span in spans) {
        collect(span);
      }
      expect(colours.length, greaterThanOrEqualTo(3), reason: '$mode');
      expect(find.textContaining('after', findRichText: true), findsOneWidget);
    }
  });

  testWidgets('new-file patch shows highlighted code instead of raw headers',
      (tester) async {
    await tester.pumpWidget(_host(const PatchPreview(
      file: 'main.go',
      mode: DiffMode.split,
      text: 'diff --git a/main.go b/main.go\nnew file mode 100644\n'
          '--- /dev/null\n+++ b/main.go\n@@ -0,0 +1,2 @@\n'
          '+package main\n+var name = "hello"\n',
    )));
    expect(find.textContaining('diff --git'), findsNothing);
    expect(find.text('1'), findsOneWidget);
    expect(find.textContaining('package main', findRichText: true),
        findsOneWidget);
    final code =
        tester.getRect(find.textContaining('package main', findRichText: true));
    expect(code.width, greaterThan(600));
  });

  testWidgets('split view numbers both sides and keeps the hunk header',
      (tester) async {
    await tester.pumpWidget(_host(
      const DiffPane(hunks: [hunk], mode: DiffMode.split),
    ));

    expect(find.text('@@ -1,3 +1,4 @@ fn main'), findsOneWidget);
    // Old side runs 1..3 (a, b, d); new side 1..4 (a, B, c, d). The add row
    // must leave the left cell — and its number — empty.
    expect(find.text('4'), findsOneWidget,
        reason: 'only the new side reaches 4');
  });

  testWidgets(
      'clicking a modified row selects both halves and stages exactly them',
      (tester) async {
    String? patch;
    bool? reverse;

    await tester.pumpWidget(_host(
      DiffPane(
        hunks: const [hunk],
        mode: DiffMode.split,
        onApply: (p, r) {
          patch = p;
          reverse = r;
        },
      ),
    ));

    // Row 2 is the modified one: left "-b" at old line 2, right "+B" at new
    // line 2. Both number cells read "2" and both sit inside that row.
    await tester.tap(find.text('2').first);
    await tester.pump();

    await tester.tap(find.text('暂存选中行'));
    await tester.pump();

    // A modified row carries two body indices, so one click selects two lines;
    // the unselected "+c" must be dropped and the counts rewritten to match.
    expect(patch, '@@ -1,3 +1,3 @@ fn main\n a\n-b\n+B\n d\n');
    expect(reverse, isFalse);

    // Selection clears once applied, so a second click cannot stage it twice.
    patch = null;
    await tester.tap(find.text('暂存选中行'));
    await tester.pump();
    expect(patch, isNull);
  });

  testWidgets('暂存此块 stages the whole hunk without picking lines',
      (tester) async {
    String? patch;
    await tester.pumpWidget(_host(
      DiffPane(
        hunks: const [hunk],
        mode: DiffMode.split,
        onApply: (p, _) => patch = p,
      ),
    ));

    expect(find.text('点选行，⇧ 点选范围'), findsOneWidget);
    // Nothing picked yet: the partial button is there but does nothing.
    await tester.tap(find.text('暂存选中行'));
    await tester.pump();
    expect(patch, isNull);

    await tester.tap(find.text('暂存此块'));
    await tester.pump();
    expect(patch, hunk);
  });

  testWidgets('a staged file stages in reverse', (tester) async {
    bool? reverse;
    await tester.pumpWidget(_host(
      DiffPane(
        hunks: const [hunk],
        mode: DiffMode.split,
        staged: true,
        onApply: (_, r) => reverse = r,
      ),
    ));

    expect(find.text('取消暂存此块'), findsOneWidget);
    await tester.tap(find.text('2').first);
    await tester.pump();

    await tester.tap(find.text('取消暂存选中行'));
    await tester.pump();
    expect(reverse, isTrue);
  });

  testWidgets('read-only panes offer nothing to stage', (tester) async {
    await tester.pumpWidget(_host(
      const DiffPane(hunks: [hunk], mode: DiffMode.split),
    ));

    await tester.tap(find.text('2').first);
    await tester.pump();
    expect(find.text('暂存此块'), findsNothing);
    expect(find.text('暂存选中行'), findsNothing);
  });

  testWidgets('unified view renders raw patch lines', (tester) async {
    await tester.pumpWidget(_host(
      const DiffPane(hunks: [hunk], mode: DiffMode.unified),
    ));

    expect(find.text('-b'), findsOneWidget);
    expect(find.text('+B'), findsOneWidget);
    expect(find.text('+c'), findsOneWidget);
  });

  testWidgets('split view shows all 27 removed lines and can stage one',
      (tester) async {
    final removed = List.generate(27, (i) => '  "deleted_${705 + i}": true,');
    final patch =
        '@@ -702,33 +702,6 @@\n before one\n before two\n before three\n'
        '${removed.map((line) => '-$line\n').join()} after one\n after two\n after three\n';
    final starts = changeBlockRows(patch, split: true);
    expect(starts, [3]);
    final blockKey = GlobalKey();
    String? applied;
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_host(DiffPane(
      file: 'settings.json',
      hunks: [patch],
      mode: DiffMode.split,
      blockKeys: {'0:${starts.single}': blockKey},
      onApply: (p, _) => applied = p,
    )));

    final before = tester.getRect(find.text('before three').first);
    final after = tester.getRect(find.text('after one').last);
    final first = find.text(removed.first, findRichText: true);
    final firstRect = tester.getRect(first);
    expect(tester.getRect(find.byKey(blockKey)).top, firstRect.top);
    expect(firstRect.top, greaterThanOrEqualTo(before.bottom));
    for (final (i, line) in removed.indexed) {
      final text = find.text(line, findRichText: true);
      expect(text, findsOneWidget);
      final rect = tester.getRect(text);
      final gutter = tester.getRect(find.text('${705 + i}').first);
      expect(rect.left, lessThan(500));
      expect(gutter.top, rect.top);
      expect(rect.bottom, lessThanOrEqualTo(after.top));
    }
    expect(find.text('732'), findsOneWidget);
    expect(tester.getRect(find.text('after one').first).top, after.top);
    expect(tester.getRect(find.text('705').last).top, after.top);

    await tester.tap(find.text('705').first);
    await tester.pump();
    await tester.tap(find.text('暂存选中行'));
    expect(applied, contains('-${removed.first}\n'));
    expect(applied, isNot(contains('-${removed[1]}\n')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('split view shows the old text of an entirely deleted file',
      (tester) async {
    await tester.pumpWidget(_host(const PatchPreview(
      file: 'old.txt',
      mode: DiffMode.split,
      text: 'diff --git a/old.txt b/old.txt\ndeleted file mode 100644\n'
          '--- a/old.txt\n+++ /dev/null\n@@ -1,2 +0,0 @@\n'
          '-former first line\n-former last line\n',
    )));
    expect(find.text('former first line', findRichText: true), findsOneWidget);
    expect(find.text('former last line', findRichText: true), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  testWidgets('an empty patch says so instead of rendering nothing',
      (tester) async {
    await tester.pumpWidget(_host(
      const DiffPane(hunks: [], mode: DiffMode.split),
    ));
    expect(find.text('没有文本差异'), findsOneWidget);
  });

  testWidgets('every change block key is attached, so ↑/↓ can scroll to it',
      (tester) async {
    for (final mode in DiffMode.values) {
      final keys = {
        for (final row in changeBlockRows(hunk, split: mode == DiffMode.split))
          '0:$row': GlobalKey(),
      };
      expect(keys, isNotEmpty);
      await tester.pumpWidget(_host(
        DiffPane(hunks: const [hunk], mode: mode, blockKeys: keys),
      ));
      for (final key in keys.values) {
        expect(key.currentContext, isNotNull, reason: '$mode');
      }
    }
  });
}
