import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'harmony_media.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'sync_channel.dart';
import 'auto_sync.dart';
export 'auto_sync.dart' show storeSyncData;

class SyncScope extends StatefulWidget {
  const SyncScope({super.key, required this.store, required this.child});
  final LabStore store;
  final Widget child;
  @override
  State<SyncScope> createState() => _SyncScopeState();
}

class _SyncScopeState extends State<SyncScope> with WidgetsBindingObserver {
  late final _auto = AutoSync(
    widget.store,
    desktop: LabPlatform.current.desktop,
  );
  bool _settingsOpen = false;
  bool _manual = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auto.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (LabPlatform.current.desktop) return;
    _foreground = state == AppLifecycleState.resumed;
    if (_manual) return;
    if (_foreground) {
      _auto.start();
    } else {
      unawaited(_auto.pause());
    }
  }

  Future<void> _setManual(bool active) async {
    _manual = active;
    if (active) {
      // Release the port and drain a live session before manual operations.
      await _auto.pause();
    } else if (mounted && _foreground) {
      _auto.start();
    }
  }

  Future<void> settings(BuildContext context) async {
    if (_settingsOpen) return;
    _settingsOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              _SyncPage(widget.store, manual: _setManual, automatic: _auto),
        ),
      );
    } finally {
      _settingsOpen = false;
      if (_manual) await _setManual(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auto.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> openSync(BuildContext context, LabStore store) async {
  final scope = context.findAncestorStateOfType<_SyncScopeState>();
  if (scope != null) return scope.settings(context);
  await Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => _SyncPage(store)));
}

class _SyncPage extends StatefulWidget {
  final LabStore store;
  final Future<void> Function(bool active)? manual;
  final AutoSync? automatic;
  const _SyncPage(this.store, {this.manual, this.automatic});
  @override
  State<_SyncPage> createState() => _SyncState();
}

class _SyncState extends State<_SyncPage> {
  final bool _desktop = LabPlatform.current.desktop;
  final _address = TextEditingController();
  final _code = TextEditingController();
  List<String> _addresses = [];
  SyncPair? _paired;
  SyncPair? _invite;
  ServerSocket? _listener;
  Socket? _socket;
  Timer? _expiry;
  bool _loading = true;
  bool _busy = false;
  bool _error = false;
  String _status = '';

  File get _pairFile => File('${widget.store.rootPath}/.labnote-pair.json');

  SyncData get _data => storeSyncData(widget.store, _remember);

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_changed);
    _load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _beginManual() async {
    setState(() => _busy = true);
    await widget.manual?.call(true);
  }

  void _finishManual() {
    if (!mounted) return;
    setState(() => _busy = false);
    if (_listener == null && _socket == null) {
      unawaited(widget.manual?.call(false));
    }
  }

  Future<void> _load() async {
    try {
      if (!mounted) return;
      if (await _pairFile.exists()) {
        final saved = jsonDecode(await _pairFile.readAsString()) as Map;
        _paired = SyncPair.parse(saved['pair'] as String);
      }
    } catch (_) {
      if (!mounted) return;
      widget.store.setSyncStatus('请重新配对');
      _show('无法读取已有配对，请重新配对。', error: true);
    }
    if (!mounted) return;
    _address.text = _paired?.address.address ?? '';
    if (_desktop) await _refresh();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _refresh() async {
    try {
      final items = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: true,
      );
      final ips = items
          .expand((n) => n.addresses)
          .where(privateAddress)
          .map((e) => e.address)
          .toSet()
          .toList();
      if (!mounted) return;
      setState(() {
        _addresses = ips;
        if (!ips.contains(_address.text)) {
          _address.text = ips.firstOrNull ?? '';
        }
      });
    } on SocketException {
      _show('无法读取局域网地址，请检查网络连接后刷新。', error: true);
    }
  }

  Future<void> _remember(SyncPair value) async {
    final tmp = File('${_pairFile.path}.tmp');
    try {
      if (_paired?.code != value.code && widget.store.autoSyncEnabled) {
        await widget.store.setAutoSync(false);
      }
      await tmp.writeAsString(jsonEncode({'pair': value.qrText}), flush: true);
      await tmp.rename(_pairFile.path);
      if (_paired?.code != value.code) widget.store.clearSyncReceipt();
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
    if (mounted) setState(() => _paired = value);
  }

  void _show(String message, {bool error = false}) {
    if (mounted) {
      setState(() {
        _status = message;
        _error = error;
      });
    }
  }

  Future<void> _forget() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解除本机配对？'),
        content: const Text('实验记录会保留。下次同步前需重新扫码。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('解除'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await _beginManual();
      if (!mounted) return;
      await widget.store.setAutoSync(false);
      if (await _pairFile.exists()) await _pairFile.delete();
      widget.store.clearSyncReceipt();
      widget.store.setSyncStatus('未配对');
      if (mounted) setState(() => _paired = null);
      _show('本机已解除配对。');
    } on FileSystemException {
      _show('无法移除配对信息，请检查数据目录权限。', error: true);
    } catch (e) {
      _failed(e);
    } finally {
      _finishManual();
    }
  }

  Future<bool> _confirm(String code) async {
    if (!mounted) return false;
    Timer? expiry;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        expiry ??= Timer(const Duration(seconds: 100), () {
          if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) {
            Navigator.pop(ctx, false);
          }
        });
        return AlertDialog(
          title: const Text('确认手机配对'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '请确认手机显示相同的核对码。配对后，两端将合并所有实验记录。'
                '${_paired == null ? '' : '本机原有配对将被替换。'}',
              ),
              const SizedBox(height: 16),
              Text(
                code,
                style: Theme.of(ctx).textTheme.headlineMedium?.copyWith(
                  letterSpacing: 6,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('拒绝'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('一致，开始同步'),
            ),
          ],
        );
      },
    );
    expiry?.cancel();
    return mounted && ok == true;
  }

  void _failed(Object error) {
    if (!mounted) return;
    final msg = switch (error) {
      SyncError e => e.message,
      TimeoutException() => '连接超时。请在电脑上重新开始等待，再用手机重试。',
      SocketException() => '无法连接。请确认两端在同一局域网，电脑允许专用网络访问，核对电脑地址后重试。',
      FileSystemException() => '数据读写失败，请检查附件、存储空间和目录权限。',
      FormatException() => '同步数据格式无效，请检查记录和应用版本。',
      _ => '同步未完成，请核对两端记录后重试。',
    };
    widget.store.setSyncStatus(switch (error) {
      SyncError e => e.status,
      TimeoutException() || SocketException() => '连接失败',
      _ => '同步未完成',
    });
    _show(msg, error: true);
  }

  void _succeeded(int count) {
    if (!mounted) return;
    widget.store.setSyncStatus(null);
    final pending = widget.store.syncLabel == '待同步';
    _show('本机已处理 $count 项变更。${pending ? '同步期间有新修改，请再次同步。' : '同步完成。'}');
  }

  void _stop() {
    _expiry?.cancel();
    _listener?.close();
    _listener = null;
    _invite = null;
  }

  Future<void> _host(bool pairing) async {
    if (_busy || _listener != null) return;
    try {
      await _beginManual();
      if (!mounted) return;
      final ip = parseAddress(_address.text);
      final ticket = pairing
          ? await SyncPair.create(ip)
          : SyncPair.manual(ip.address, _paired!.code);
      if (!mounted) return;
      final listener = await ServerSocket.bind(ip, syncPort);
      if (!mounted) {
        await listener.close();
        return;
      }
      _listener = listener;
      _invite = pairing ? ticket : null;
      _expiry = Timer(const Duration(minutes: 5), () {
        _stop();
        widget.store.setSyncStatus('等待超时');
        _finishManual();
        _show('等待超时，已关闭连接。请重新开始等待，再用手机重试。', error: true);
      });
      _show('等待手机连接，5 分钟内有效。离开本页会停止等待。');
      listener.listen(
        (connection) async {
          if (_listener != listener ||
              !mounted ||
              !privateAddress(connection.remoteAddress)) {
            connection.destroy();
            return;
          }
          // One accepted socket consumes this invitation, even on authentication failure.
          _stop();
          _socket = connection;
          setState(() => _busy = true);
          _show('正在验证手机连接…');
          try {
            final n = await hostSync(
              connection,
              ticket,
              _data,
              pairing: pairing,
              approve: _confirm,
              progress: _show,
            );
            _succeeded(n);
          } catch (e) {
            _failed(e);
          } finally {
            _socket = null;
            _finishManual();
          }
        },
        onError: (Object error) {
          if (_listener == listener) {
            _stop();
            _failed(error);
            _finishManual();
          }
        },
      );
    } catch (e) {
      _stop();
      _failed(e);
    } finally {
      _finishManual();
    }
  }

  Future<void> _join({SyncPair? scanned, bool pairing = false}) async {
    if (_busy) return;
    try {
      final ticket =
          scanned ??
          SyncPair.manual(_address.text, pairing ? _code.text : _paired!.code);
      _address.text = ticket.address.address;
      if (pairing) {
        final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('配对并合并实验？'),
            content: Text(
              '只连接自己的电脑。确认后，两端将交换并合并所有实验记录和附件。'
              '${_paired == null ? '' : '本机原有配对将被替换。'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('配对'),
              ),
            ],
          ),
        );
        if (!mounted || yes != true) return;
      }
      _code.clear();
      await _beginManual();
      if (!mounted) return;
      _show('正在连接电脑…');
      final socket = await Socket.connect(
        ticket.address,
        syncPort,
        timeout: const Duration(seconds: 9),
      );
      if (!mounted) {
        socket.destroy();
        return;
      }
      _socket = socket;
      final n = await phoneSync(
        socket,
        ticket,
        _data,
        pairing: pairing,
        progress: _show,
      );
      _succeeded(n);
    } catch (e) {
      _failed(e);
    } finally {
      _socket = null;
      _finishManual();
    }
  }

  Future<void> _scan() async {
    if (LabPlatform.current == LabPlatform.harmony) {
      String? raw;
      try {
        raw = await HarmonyCapture.scan();
      } catch (_) {
        if (mounted) _show('无法启动扫码，请使用手动配对。', error: true);
        return;
      }
      if (!mounted || raw == null) return;
      try {
        await _join(scanned: SyncPair.parse(raw), pairing: true);
      } on SyncError {
        _show('二维码不匹配，请扫描 LabNote 电脑端配对码。', error: true);
      }
      return;
    }
    final result = await Navigator.of(
      context,
    ).push<SyncPair>(MaterialPageRoute(builder: (_) => const _PairScanner()));
    if (mounted && result != null) await _join(scanned: result, pairing: true);
  }

  @override
  void dispose() {
    widget.store.removeListener(_changed);
    _stop();
    _socket?.destroy();
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  List<Widget> _windows() {
    if (_listener != null) {
      return [
        if (_invite != null) ...[
          Center(
            child: QrImageView(
              data: _invite!.qrText,
              size: 194,
              backgroundColor: Colors.white,
              semanticsLabel: '一次性配对二维码',
            ),
          ),
          const SizedBox(height: 8),
          const Text('用手机扫描二维码，或在手机端输入下面的地址和配对码。请勿分享此码。'),
        ],
        const SizedBox(height: 10),
        SelectableText('电脑地址　${_address.text}'),
        if (_invite != null)
          SelectableText(
            _invite!.grouped,
            style: const TextStyle(
              fontSize: 16,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
            ),
          ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () {
            _stop();
            _show('已停止等待。');
            _finishManual();
          },
          child: const Text('停止等待'),
        ),
      ];
    }
    return [
      const Text('连接同一局域网，选择手机可访问的电脑地址。首次使用时，请在手机的设备同步页扫码配对。'),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _addresses.isEmpty
                ? const Text('没有可用的局域网地址，请连接 Wi-Fi 或手机热点。')
                : DropdownButtonFormField<String>(
                    key: ValueKey(_address.text),
                    initialValue: _address.text,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '电脑地址',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final ip in _addresses)
                        DropdownMenuItem(value: ip, child: Text(ip)),
                    ],
                    onChanged: (v) {
                      if (v != null) _address.text = v;
                    },
                  ),
          ),
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: '刷新地址',
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (_paired != null) ...[
        if (_addresses.isNotEmpty &&
            !_addresses.contains(_paired!.address.address))
          Text(
            '原地址 ${_paired!.address.address} 已不可用。请选取手机可访问的新地址。',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const Text('地址变化时，点「等待已配对手机同步」，在手机上填入新地址并点「立即同步」。成功后两端会记住新地址。'),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _addresses.isEmpty ? null : () => _host(false),
          icon: const Icon(Icons.sync),
          label: const Text('等待已配对手机同步'),
        ),
        const SizedBox(height: 10),
      ],
      if (_paired == null)
        FilledButton.icon(
          onPressed: _addresses.isEmpty ? null : () => _host(true),
          icon: const Icon(Icons.qr_code_2),
          label: const Text('生成配对二维码'),
        )
      else
        OutlinedButton(
          onPressed: _addresses.isEmpty ? null : () => _host(true),
          child: const Text('重新配对'),
        ),
    ];
  }

  List<Widget> _mobile() => [
    const Text('两端需能通过局域网直接连接。请在电脑上打开「设备同步」。'),
    const SizedBox(height: 14),
    if (_paired != null) ...[
      const Text('在电脑上点「等待已配对手机同步」。若地址变化，请在下方填入电脑显示的新地址，再点「立即同步」。同步成功后会记住新地址。'),
      const SizedBox(height: 12),
      _inputAddress(),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: () => _join(),
        icon: const Icon(Icons.sync),
        label: const Text('立即同步'),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _scan,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('重新扫码配对'),
      ),
    ] else
      FilledButton.icon(
        onPressed: _scan,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('扫描电脑配对码'),
      ),
    const SizedBox(height: 12),
    ExpansionTile(
      initiallyExpanded:
          LabPlatform.current == LabPlatform.harmony && _paired == null,
      title: const Text('手动配对'),
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        if (_paired == null) ...[_inputAddress(), const SizedBox(height: 12)],
        TextField(
          controller: _code,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: '电脑配对码',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => _join(pairing: true),
          child: const Text('配对并同步'),
        ),
        const SizedBox(height: 10),
      ],
    ),
  ];

  Widget _inputAddress() => TextField(
    controller: _address,
    keyboardType: TextInputType.numberWithOptions(decimal: true),
    decoration: const InputDecoration(
      labelText: '电脑地址',
      hintText: '192.168.1.9',
      border: OutlineInputBorder(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final store = widget.store;
    final last = store.lastSynced;
    final record = store.current;
    final receipt = record == null
        ? null
        : store.acknowledgedRevision(record.id);
    final auto =
        _paired != null && store.autoSyncEnabled && !_busy && _listener == null
        ? widget.automatic
        : null;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (popped) _stop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('设备同步'),
          automaticallyImplyLeading: !_busy,
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 530),
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                children: [
                  if (_loading) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    const Text('正在准备同步，请稍候…'),
                  ] else ...[
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.smartphone,
                              size: 38,
                              color: colors.onPrimaryContainer,
                            ),
                            const SizedBox(width: 16),
                            Icon(
                              Icons.sync_alt,
                              size: 32,
                              color: colors.onPrimaryContainer,
                            ),
                            const SizedBox(width: 16),
                            Icon(
                              Icons.monitor,
                              size: 43,
                              color: colors.onPrimaryContainer,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _desktop ? '配对手机' : '办公室电脑',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        Text(
                          _paired == null ? '未配对' : '已配对',
                          style: TextStyle(color: colors.primary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (last != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          '上次成功同步　${last.toString().substring(0, 16)}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (_paired != null && record != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          '当前实验 · ' +
                              record.title +
                              '\n' +
                              (receipt == record.revision
                                  ? '对方已确认本次发送的版本 ' + receipt!.substring(0, 8)
                                  : receipt == null
                                  ? '当前实验尚无发送回执'
                                  : '上次确认版本 ' +
                                        receipt.substring(0, 8) +
                                        '，与当前版本不同'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (_paired != null && store.hasPendingSync)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: Text('本机还有待同步的变更'),
                      ),
                    if (auto != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          '自动同步 · ' + auto.status,
                          style: TextStyle(
                            color: auto.lastError == null
                                ? colors.primary
                                : colors.error,
                          ),
                        ),
                      ),
                    if (_status.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _status,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: _error ? colors.error : colors.primary,
                            ),
                          ),
                        ),
                      ),
                    if (_busy) ...[
                      const LinearProgressIndicator(),
                      if (_socket != null)
                        TextButton(
                          onPressed: () => _socket?.destroy(),
                          child: const Text('断开连接'),
                        ),
                    ] else ...[
                      ...(_desktop ? _windows() : _mobile()),
                      if (_listener == null && _paired != null) ...[
                        const Divider(height: 28),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('连接后自动同步'),
                          subtitle: Text(
                            _desktop
                                ? '两端都开启后生效。电脑等待已配对的手机，停留在本页也能自动同步。'
                                : '两端都开启后生效。回到应用立即尝试，前台每分钟同步一次，停留在本页也能自动同步。',
                          ),
                          value: widget.store.autoSyncEnabled,
                          onChanged: (value) async {
                            try {
                              await _beginManual();
                              if (!mounted) return;
                              await widget.store.setAutoSync(value);
                              if (!value) widget.store.setSyncStatus(null);
                              _show(
                                value ? '已开启。请在另一台设备上也开启自动同步。' : '本机已关闭自动同步。',
                              );
                            } catch (e) {
                              _failed(e);
                            } finally {
                              _finishManual();
                            }
                          },
                        ),
                        TextButton(
                          onPressed: _forget,
                          child: const Text('解除本机配对'),
                        ),
                      ],
                    ],
                    const SizedBox(height: 16),
                    Text(
                      '加密直连 · 双向同步 · 只传输缺少的附件',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PairScanner extends StatefulWidget {
  const _PairScanner();
  @override
  State<_PairScanner> createState() => _ScannerState();
}

class _ScannerState extends State<_PairScanner> {
  bool _finished = false;
  String _hint = '对准电脑端显示的配对二维码';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('扫码配对')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              errorBuilder: (context, error) =>
                  const Center(child: Text('相机不可用，请返回手动配对。')),
              onDetect: (capture) {
                if (_finished || !mounted) return;
                for (final code in capture.barcodes) {
                  try {
                    final pair = SyncPair.parse(code.rawValue ?? '');
                    _finished = true;
                    Navigator.pop(context, pair);
                    return;
                  } on SyncError {
                    setState(() => _hint = '二维码不匹配，请扫描 LabNote 电脑端配对码。');
                  }
                }
              },
            ),
          ),
          Padding(padding: const EdgeInsets.all(20), child: Text(_hint)),
        ],
      ),
    ),
  );
}
