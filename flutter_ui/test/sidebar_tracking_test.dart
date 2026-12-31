import 'dart:async';
import 'dart:io' show Platform;

import 'package:cgit_flutter/git.dart';
import 'package:cgit_flutter/main.dart';
import 'package:cgit_flutter/prefs.dart';
import 'package:cgit_flutter/src/rust/frb_generated.dart'
    show RustLib, RustLibApi;
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repos = [
  RepoRef(path: '/workspace/api', name: 'api', branch: 'main'),
  RepoRef(path: '/workspace/web', name: 'web', branch: 'main'),
];

class _GitApi extends RustLibApi {
  var fetched = Completer<void>();
  List<RepoRef> repos = _repos;
  final fetches = <String>[];
  final fetchGates = <String, Completer<void>>{};
  final fetchFailures = <String, String>{};
  final branchUpdates = <String>[];
  final branchPushes = <String>[];
  final createdBranches = <String>[];
  final tagActions = <String>[];
  final tagTargets = <String?>[];
  List<String> otherBranches = const [];
  final remoteBranches = <String, List<String>>{};
  List<String> tags = const [];
  List<StashEntry> stashes = const [];
  final currentBranches = <String, String>{};
  final pulls = <String>[];
  final pullFailures = <String, String>{};
  final updated = <String>{};
  final pullGates = <String, Completer<void>>{};
  Completer<void>? branchUpdateGate;
  String? fetchFailure;

  void reset() {
    fetched = Completer<void>();
    repos = _repos;
    fetches.clear();
    fetchGates.clear();
    fetchFailures.clear();
    branchUpdates.clear();
    branchPushes.clear();
    createdBranches.clear();
    tagActions.clear();
    tagTargets.clear();
    otherBranches = const [];
    remoteBranches.clear();
    tags = const [];
    stashes = const [];
    currentBranches.clear();
    pulls.clear();
    pullFailures.clear();
    updated.clear();
    pullGates.clear();
    branchUpdateGate = null;
    fetchFailure = null;
  }

  @override
  Future<Workspace> crateApiWatchOpenWorkspace({required String path}) async =>
      Workspace(root: '/workspace', repos: repos);

  @override
  Stream<String> crateApiWatchWatchRepo({required String path}) =>
      const Stream.empty();

  @override
  Future<List<BranchInfo>> crateApiGitGetBranches(
          {required String path}) async =>
      [
        BranchInfo(name: currentBranches[path] ?? 'main', isCurrent: true),
        for (final name in otherBranches)
          BranchInfo(name: name, isCurrent: false),
      ];

  @override
  Future<Tracking> crateApiGitGetBranchTracking({required String path}) async {
    return Tracking(
      branch: 'main',
      upstream: 'origin/main',
      ahead: BigInt.zero,
      behind: fetched.isCompleted && !updated.contains(path)
          ? BigInt.from(3)
          : BigInt.zero,
    );
  }

  @override
  Future<String> crateApiGitGitFetch({required String path}) async {
    fetches.add(path);
    final gate = fetchGates[path] ?? fetched;
    if (!gate.isCompleted) await gate.future;
    final failure = fetchFailures[path] ?? fetchFailure;
    if (failure != null) throw failure;
    return '';
  }

  @override
  Future<String> crateApiGitUpdateBranch(
      {required String path, required String name}) async {
    branchUpdates.add('$path:$name');
    if (branchUpdateGate != null) await branchUpdateGate!.future;
    return 'Updated $path';
  }

  @override
  Future<String> crateApiGitPushBranch(
      {required String path, required String name}) async {
    branchPushes.add('$path:$name');
    return 'Pushed $path';
  }

  @override
  Future<void> crateApiGitCreateBranch(
      {required String path,
      required String name,
      required bool checkout,
      String? base}) async {
    createdBranches.add('$path:$name:$base:$checkout');
    if (checkout) currentBranches[path] = name;
  }

  @override
  Future<String> crateApiGitGitPull(
      {required String path, String? strategy}) async {
    expect(strategy, isNull, reason: 'keep the default ff-only strategy');
    pulls.add(path);
    await pullGates[path]?.future;
    final failure = pullFailures[path];
    if (failure != null) throw failure;
    updated.add(path);
    return 'Updated $path';
  }

  @override
  Future<List<FileStatus>> crateApiGitGetStatus({required String path}) async =>
      [];

  @override
  Future<List<GraphCommit>> crateApiGitGetGraph(
          {required String path,
          required BigInt limit,
          String? refName}) async =>
      [];

  @override
  Future<List<String>> crateApiGitGetConflicts({required String path}) async =>
      [];

  @override
  Future<String> crateApiGitGetRepoState({required String path}) async => '';

  @override
  Future<List<String>> crateApiGitGetTags({required String path}) async => tags;

  @override
  Future<String> crateApiGitCreateTag({
    required String path,
    required String name,
    required String message,
    String? oid,
  }) async {
    tagTargets.add(oid);
    tagActions.add('create:$path:$name');
    return '';
  }

  @override
  Future<String> crateApiGitPushTag(
      {required String path, required String name}) async {
    tagActions.add('push:$path:$name');
    return '';
  }

  @override
  Future<List<RemoteInfo>> crateApiGitGetRemotes(
          {required String path}) async =>
      [];

  @override
  Future<List<StashEntry>> crateApiGitStashList({required String path}) async =>
      stashes;

  @override
  Future<List<String>> crateApiGitGetRemoteBranches(
          {required String path}) async =>
      remoteBranches[path] ?? const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final api = _GitApi();
  RustLib.initMock(api: api);
  setUp(api.reset);

  Future<void> openWorkspace(WidgetTester tester) async {
    api.fetched.complete();
    final prefs = await Prefs.load();
    await tester.pumpWidget(CGitApp(startPath: '/workspace', prefs: prefs));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  testWidgets('workspace rescans, retains selection, and recovers when empty',
      (tester) async {
    final apiRepo = _repos.first;
    final webRepo = _repos.last;
    const worker =
        RepoRef(path: '/workspace/worker', name: 'worker', branch: 'main');
    api.repos = [webRepo];
    await openWorkspace(tester);
    expect(find.text('workspace / web'), findsOneWidget);
    expect(find.text('web'), findsOneWidget);

    Future<void> rescan(List<RepoRef> repos) async {
      api.repos = repos;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    await rescan([apiRepo, webRepo]);
    expect(find.text('api'), findsOneWidget);
    expect(find.text('workspace / web'), findsOneWidget);

    await rescan([webRepo, worker]);
    expect(find.text('api'), findsNothing);
    expect(find.text('worker'), findsOneWidget);
    expect(find.text('workspace / web'), findsOneWidget);

    await tester.tap(find.text('web'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('web · 本地分支'), findsOneWidget);
    await rescan([worker]);
    expect(find.text('workspace / web'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await rescan([worker]);
    expect(find.text('web'), findsNothing);
    expect(find.text('workspace / worker'), findsOneWidget);

    await rescan([]);
    expect(find.text('worker'), findsNothing);
    expect(find.text('工作区暂无 Git 仓库'), findsOneWidget);

    await rescan([apiRepo]);
    expect(find.text('api'), findsOneWidget);
    expect(find.text('workspace / api'), findsOneWidget);
    expect(api.fetches, [webRepo.path]);
  });

  testWidgets('workspace fetch reveals behind counts in the sidebar',
      (tester) async {
    final prefs = await Prefs.load();
    await tester.pumpWidget(CGitApp(startPath: '/workspace', prefs: prefs));
    await tester.pumpAndSettle();

    expect(api.fetches, ['/workspace/api', '/workspace/web']);
    expect(find.text('↓3'), findsNothing);

    await tester.runAsync(() async {
      api.fetched.complete();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    // Two repo rows, the current branch row, and the active repo's toolbar.
    expect(find.text('↓3'), findsNWidgets(4));
  });

  Future<void> updateCurrentBranch(WidgetTester tester) async {
    await tester.tap(find.text('main').last, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();
  }

  testWidgets('branch update does not wait for another repos background fetch',
      (tester) async {
    api.fetchGates['/workspace/web'] = Completer<void>();
    await openWorkspace(tester);
    expect(api.fetches, ['/workspace/api', '/workspace/web']);

    await updateCurrentBranch(tester);
    expect(api.branchUpdates, ['/workspace/api:main']);
    expect(api.fetchGates['/workspace/web']!.isCompleted, isFalse);

    api.fetchGates['/workspace/web']!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('update waits for its own fetch and keeps the clicked repo',
      (tester) async {
    final prefs = await Prefs.load();
    await tester.pumpWidget(CGitApp(startPath: '/workspace', prefs: prefs));
    await tester.pumpAndSettle();
    await updateCurrentBranch(tester);
    expect(api.branchUpdates, isEmpty);
    expect(find.textContaining('等待当前仓库抓取完成'), findsOneWidget);

    await tester.tap(find.text('web').last);
    await tester.pumpAndSettle();
    api.fetched.complete();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(api.branchUpdates, ['/workspace/api:main']);
  });

  testWidgets('toolbar pull is accepted during background fetch failure',
      (tester) async {
    final prefs = await Prefs.load();
    await tester.pumpWidget(CGitApp(startPath: '/workspace', prefs: prefs));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();
    expect(find.textContaining('等待当前仓库抓取完成'), findsOneWidget);
    expect(api.pulls, isEmpty);

    api.fetchFailure = 'fatal: network unavailable';
    api.fetched.complete();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(api.pulls, ['/workspace/api', '/workspace/web']);
  });

  testWidgets('background completion does not release a running user action',
      (tester) async {
    final otherFetch = Completer<void>();
    api.fetchGates['/workspace/web'] = otherFetch;
    api.branchUpdateGate = Completer<void>();
    await openWorkspace(tester);
    await updateCurrentBranch(tester);
    expect(api.branchUpdates, ['/workspace/api:main']);

    otherFetch.complete();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();
    expect(api.pulls, isEmpty);

    api.branchUpdateGate!.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();
    expect(api.pulls, ['/workspace/api', '/workspace/web']);
  });

  Future<void> openRepoMenu(WidgetTester tester, String repo) async {
    await tester.tap(find.text(repo).last, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
  }

  testWidgets('sidebar expands remote branches, tags and stashes separately',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    api.remoteBranches['/workspace/api'] =
        List.generate(12, (i) => 'origin/branch-${i + 1}');
    api.tags = List.generate(12, (i) => 'tag-${i + 1}');
    api.stashes = List.generate(
        12, (i) => StashEntry(index: BigInt.from(i), message: 'stash-${i + 1}'));
    await openWorkspace(tester);

    final loadMore = find.text('加载更多');
    final remoteHeading = find.text('远端分支');
    expect(find.text('origin/branch-1'), findsNothing);
    expect(loadMore, findsNWidgets(2));
    await tester.tap(remoteHeading);
    await tester.pumpAndSettle();
    for (final prefix in ['origin/branch', 'tag', 'stash']) {
      expect(find.text('$prefix-10'), findsOneWidget);
      expect(find.text('$prefix-11'), findsNothing);
    }
    expect(loadMore, findsNWidgets(3));

    for (final prefix in ['origin/branch', 'tag', 'stash']) {
      expect(find.text('$prefix-11'), findsNothing);
      await tester.tap(loadMore.first);
      await tester.pumpAndSettle();
      expect(find.text('$prefix-12'), findsOneWidget);
    }
    expect(loadMore, findsNothing);
    await tester.tap(remoteHeading);
    await tester.pumpAndSettle();
    expect(find.text('origin/branch-1'), findsNothing);
    expect(find.text('tag-12'), findsOneWidget);
    expect(find.text('stash-12'), findsOneWidget);
    await tester.tap(remoteHeading);
    await tester.pumpAndSettle();
    expect(find.text('origin/branch-12'), findsOneWidget);
  });

  testWidgets('repo menu searches remote branches beyond its default ten',
      (tester) async {
    api.remoteBranches['/workspace/web'] =
        List.generate(12, (i) => 'origin/web-branch-${i + 1}');
    await openWorkspace(tester);
    await openRepoMenu(tester, 'web');

    expect(find.text('origin/web-branch-10'), findsOneWidget);
    expect(find.text('origin/web-branch-11'), findsNothing);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'web-branch-12');
    await tester.pumpAndSettle();
    expect(find.text('origin/web-branch-12'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
  });

  testWidgets('repo menu updates the clicked repo using its live branch',
      (tester) async {
    api.currentBranches['/workspace/web'] = 'develop';
    await openWorkspace(tester);
    await openRepoMenu(tester, 'web');
    expect(find.text("从 'develop' 新建分支…"), findsOneWidget);
    expect(find.text('web · 本地分支'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '更新');
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新').last);
    await tester.pumpAndSettle();
    expect(api.branchUpdates, ['/workspace/web:develop']);
    expect(find.text('workspace / api'), findsOneWidget);
  });

  testWidgets('repo menu fetches only the clicked repo', (tester) async {
    await openWorkspace(tester);
    api.fetches.clear();
    await openRepoMenu(tester, 'web');
    await tester.enterText(find.byType(TextField).last, '抓取');
    await tester.pumpAndSettle();
    await tester.tap(find.text('抓取').last);
    await tester.pumpAndSettle();

    expect(api.fetches, ['/workspace/web']);
    expect(api.pulls, isEmpty);
    expect(find.text('workspace / api'), findsOneWidget);
  });

  testWidgets('repo menu push waits for the clicked repos fetch',
      (tester) async {
    final gate = Completer<void>();
    api.fetchGates['/workspace/web'] = gate;
    await openWorkspace(tester);
    await openRepoMenu(tester, 'web');
    await tester.tap(find.text('推送').last);
    await tester.pumpAndSettle();
    expect(api.branchPushes, isEmpty);
    expect(find.textContaining('等待当前仓库抓取完成'), findsOneWidget);
    gate.complete();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(api.branchPushes, ['/workspace/web:main']);
    expect(find.text('workspace / api'), findsOneWidget);
  });

  testWidgets('repo menu creates and checks out a branch only in clicked repo',
      (tester) async {
    await openWorkspace(tester);
    await openRepoMenu(tester, 'web');
    await tester.tap(find.text("从 'main' 新建分支…"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'feature/menu');
    await tester.tap(find.text('创建并检出'));
    await tester.pumpAndSettle();
    expect(api.createdBranches, ['/workspace/web:feature/menu:main:true']);
    expect(find.text('feature/menu'), findsOneWidget);
    expect(find.text('workspace / api'), findsOneWidget);
  });

  testWidgets('repo menu branch creation can be cancelled', (tester) async {
    await openWorkspace(tester);
    await openRepoMenu(tester, 'api');
    await tester.tap(find.text("从 'main' 新建分支…"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.createdBranches, isEmpty);
  });

  for (final push in [false, true]) {
    final action = push ? 'creates and pushes' : 'creates';
    testWidgets('repo menu $action a tag in the clicked repo',
        (tester) async {
      await openWorkspace(tester);
      await openRepoMenu(tester, 'web');
      await tester.tap(find.text('添加标签…'));
      await tester.pumpAndSettle();
      expect(find.text('web · 在 HEAD 上打标签'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'v1.0');
      if (push) {
        await tester.tap(find.byTooltip('更多创建方式'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(push ? '创建并推送' : '创建'));
      await tester.pumpAndSettle();
      expect(api.tagActions, [
        'create:/workspace/web:v1.0',
        if (push) 'push:/workspace/web:v1.0',
      ]);
      expect(api.tagTargets, [null]);
      expect(find.text('workspace / api'), findsOneWidget);
    });
  }

  for (final (branch, ref, push) in [
    ('main', 'refs/heads/main', false),
    ('apps', 'refs/heads/apps', false),
    ('origin/apps', 'refs/remotes/origin/apps', true),
  ]) {
    testWidgets('branch menu creates a tag at $ref', (tester) async {
      api.otherBranches = ['apps'];
      api.remoteBranches['/workspace/api'] = ['origin/apps'];
      await openWorkspace(tester);
      if (branch == 'origin/apps') {
        await tester.tap(find.text('远端分支'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(branch).last, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建标签…'));
      await tester.pumpAndSettle();

      expect(find.text('在 $branch 上打标签'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'v1.0');
      if (push) {
        await tester.tap(find.byTooltip('更多创建方式'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(push ? '创建并推送' : '创建'));
      await tester.pumpAndSettle();

      expect(api.tagTargets, [ref]);
      expect(api.tagActions, [
        'create:/workspace/api:v1.0',
        if (push) 'push:/workspace/api:v1.0',
      ]);
    });
  }

  testWidgets('active repo menu creates and refreshes its branch',
      (tester) async {
    await openWorkspace(tester);
    await openRepoMenu(tester, 'api');
    await tester.tap(find.text("从 'main' 新建分支…"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'feature/active');
    await tester.tap(find.text('创建并检出'));
    await tester.pumpAndSettle();
    expect(api.createdBranches, ['/workspace/api:feature/active:main:true']);
    expect(find.text('feature/active'), findsWidgets);
    expect(find.text('workspace / api'), findsOneWidget);
  });

  testWidgets(
      'detached repo menu can create from HEAD and retains network actions',
      (tester) async {
    api.currentBranches['/workspace/web'] = '';
    await openWorkspace(tester);
    await openRepoMenu(tester, 'web');
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('推送'), findsNWidgets(2));
    await tester.tap(find.text("从 'HEAD' 新建分支…"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'feature/detached');
    await tester.tap(find.text('创建并检出'));
    await tester.pumpAndSettle();
    expect(api.createdBranches, ['/workspace/web:feature/detached:HEAD:true']);
    expect(find.text('workspace / api'), findsOneWidget);
  });

  testWidgets('operation failures open complete details automatically',
      (tester) async {
    await openWorkspace(tester);
    final error =
        List.generate(100, (i) => 'fatal: failure line $i').join('\n');
    api.pullFailures['/workspace/api'] = error;
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();

    expect(find.text('操作失败'), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    final details = find.descendant(
        of: find.byType(Dialog), matching: find.byType(SelectableText));
    expect(tester.widget<SelectableText>(details).data, contains(error));
    expect(find.text('确定').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.widget<SelectableText>(details).data, contains(error));
  });

  testWidgets('fetch button fetches the whole workspace from any selection',
      (tester) async {
    await openWorkspace(tester);
    await tester.tap(find.text('web').last);
    await tester.pumpAndSettle();
    api.fetches.clear();

    await tester.tap(find.text('抓取'));
    await tester.pumpAndSettle();

    expect(api.fetches, ['/workspace/api', '/workspace/web']);
    expect(api.pulls, isEmpty);
    expect(find.text('抓取完成。已抓取 2 个仓库'), findsOneWidget);
  });

  testWidgets('fetch shortcut continues after a repo fails', (tester) async {
    await openWorkspace(tester);
    api.fetches.clear();
    api.fetchFailures['/workspace/api'] = 'fatal: network unavailable';

    final modifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();

    expect(api.fetches, ['/workspace/api', '/workspace/web']);
    expect(find.textContaining('api：fatal: network unavailable'), findsWidgets);
  });

  testWidgets('pull button updates every repo after changing the selection',
      (tester) async {
    await openWorkspace(tester);
    await tester.tap(find.text('web').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();

    expect(api.pulls, ['/workspace/api', '/workspace/web']);
    expect(find.text('↓3'), findsNothing);
    expect(find.text('拉取完成。已拉取 2 个仓库'), findsOneWidget);
  });

  testWidgets('pull refreshes each repo while the next repo is still pulling',
      (tester) async {
    api.repos = [
      ..._repos,
      const RepoRef(path: '/workspace/db', name: 'db', branch: 'main'),
    ];
    final webPull = api.pullGates['/workspace/web'] = Completer<void>();
    final dbPull = api.pullGates['/workspace/db'] = Completer<void>();
    await openWorkspace(tester);
    await tester.tap(find.text('web').last);
    await tester.pumpAndSettle();
    expect(find.text('↓3'), findsNWidgets(5));

    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();
    expect(api.pulls, ['/workspace/api', '/workspace/web']);
    expect(find.text('↓3'), findsNWidgets(4));

    webPull.complete();
    await tester.pumpAndSettle();
    expect(api.pulls, ['/workspace/api', '/workspace/web', '/workspace/db']);
    expect(find.text('↓3'), findsOneWidget);

    dbPull.complete();
    await tester.pumpAndSettle();
    expect(find.text('↓3'), findsNothing);
  });

  testWidgets('pull shortcut continues after failure and refreshes other repos',
      (tester) async {
    await openWorkspace(tester);
    api.pullFailures['/workspace/api'] = 'fatal: local changes block pull';

    final modifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();

    expect(api.pulls, ['/workspace/api', '/workspace/web']);
    expect(api.updated, {'/workspace/web'});
    expect(find.text('↓3'), findsNWidgets(3));
    expect(find.textContaining('api：fatal: local changes block pull'),
        findsWidgets);
  });

  testWidgets('single repo pull preserves the command output', (tester) async {
    api.repos = [_repos.first];
    await openWorkspace(tester);
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();

    expect(api.pulls, ['/workspace/api']);
    expect(find.text('拉取完成。Updated /workspace/api'), findsOneWidget);
  });

  testWidgets('pull stays serial and cannot be started twice while busy',
      (tester) async {
    await openWorkspace(tester);
    final pull = api.pullGates['/workspace/api'] = Completer<void>();
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拉取'));
    await tester.pumpAndSettle();
    expect(api.pulls, ['/workspace/api']);

    pull.complete();
    await tester.pumpAndSettle();
    expect(api.pulls, ['/workspace/api', '/workspace/web']);
  });
}
