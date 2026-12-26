import 'dart:io';
import 'package:flutter/material.dart';
import 'model.dart';

Future<void> openMediaHealth(BuildContext context, LabStore store) =>
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => _MediaHealth(store)));

class _MediaHealth extends StatefulWidget {
  const _MediaHealth(this.store);
  final LabStore store;

  @override
  State<_MediaHealth> createState() => _MediaHealthState();
}

class _MediaHealthState extends State<_MediaHealth> {
  final issues = <(String, String, String)>[];
  int done = 0, total = 0;
  bool running = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    final store = widget.store;
    final version = store.dataVersion;
    setState(() {
      running = true;
      done = 0;
      total = 0;
      error = null;
      issues.clear();
    });
    try {
      final locations = store.mediaLocations();
      total = locations.length;
      for (final entry in locations.entries) {
        if (!mounted) return;
        final name = entry.key;
        try {
          if (!await store.mediaIsValid(name, force: true)) {
            final exists = await store.mediaFile(name).exists();
            issues.add((entry.value, name, exists ? '内容损坏' : '文件缺失'));
          }
        } on FileSystemException {
          issues.add((entry.value, name, '无法读取'));
        }
        if (!mounted) return;
        setState(() => done++);
      }
      if (store.dataVersion != version) error = '检查期间实验有更新，请重新检查。';
    } catch (_) {
      error = '检查中断，请确认本机文件可读取后重试。';
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final problem = error != null || issues.isNotEmpty;
    final title = running
        ? '正在检查 $done / $total'
        : error ??
              (total == 0
                  ? '还没有附件'
                  : issues.isEmpty
                  ? '$done 个附件均通过检查'
                  : '发现 ' + issues.length.toString() + ' 个异常附件');
    return Scaffold(
      appBar: AppBar(title: const Text('检查本机附件')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (running)
                LinearProgressIndicator(
                  value: total == 0 ? null : done / total,
                ),
              const SizedBox(height: 8),
              const Text('逐个核对已保存的照片和录音，包括回收站和历史版本。同一原件只检查一次，列出一处来源。检查不会改动文件。'),
              if (!running && problem) ...[
                const SizedBox(height: 16),
                const Text(
                  '两台设备都升级后，如果另一端有完好的原件，请再同步一次。只在历史版本里保留的附件，或两端都损坏的附件，请从完整备份找回。',
                ),
              ],
              if (!running)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _scan,
                      icon: const Icon(Icons.refresh),
                      label: const Text('重新检查'),
                    ),
                  ),
                ),
              for (final (location, name, state) in issues)
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.warning_amber_rounded,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text('$state · $location'),
                    subtitle: SelectableText(name),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
