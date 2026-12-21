part of 'settings_page.dart';

/// Settings -> 云同步 (PocketBase). Server endpoint, account login/register,
/// sync preferences, and manual/full-resync triggers.
class _PocketBaseSettingsSection extends StatefulWidget {
  final AppController controller;

  const _PocketBaseSettingsSection({required this.controller});

  @override
  State<_PocketBaseSettingsSection> createState() =>
      _PocketBaseSettingsSectionState();
}

class _PocketBaseSettingsSectionState
    extends State<_PocketBaseSettingsSection> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _passwordCtrl;

  bool _obscurePassword = true;
  bool _testing = false;
  ({bool ok, String message})? _testResult;
  bool _authing = false;
  ({bool ok, String message})? _authResult;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _urlCtrl = TextEditingController(
      text: s.pbUrl.isEmpty ? PocketBaseClient.defaultBaseUrl : s.pbUrl,
    );
    _emailCtrl = TextEditingController(text: s.pbEmail);
    _passwordCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  String get _effectiveUrl =>
      widget.controller.pbClient.normalizeBaseUrl(_urlCtrl.text);

  Future<void> _testConnection() async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final msg = await widget.controller.pbClient.health(_effectiveUrl);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = (ok: true, message: '连接成功：$msg');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = (ok: false, message: '$e');
      });
    }
  }

  Future<void> _saveServerUrl() async {
    final next = _effectiveUrl;
    _urlCtrl.text = next;
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(pbUrl: next),
    );
    if (!mounted) return;
    showFToast(
      context: context,
      title: const Text('已保存服务器地址'),
      description: Text(next),
    );
  }

  Future<void> _authenticate({required bool register}) async {
    if (_authing) return;
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _authResult = (ok: false, message: '请输入邮箱和密码');
      });
      return;
    }

    setState(() {
      _authing = true;
      _authResult = null;
    });
    try {
      if (register) {
        await widget.controller.pbRegister(
          baseUrl: _effectiveUrl,
          email: email,
          password: password,
        );
      } else {
        await widget.controller.pbLogin(
          baseUrl: _effectiveUrl,
          email: email,
          password: password,
        );
      }
      if (!mounted) return;
      _passwordCtrl.clear();
      setState(() {
        _authing = false;
        _authResult = (
          ok: true,
          message: register ? '注册并登录成功，正在同步...' : '登录成功，正在同步...',
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _authing = false;
        _authResult = (ok: false, message: '$e');
      });
    }
  }

  Future<void> _logout() async {
    await widget.controller.pbLogout();
    if (!mounted) return;
    setState(() => _authResult = null);
    showFToast(context: context, title: const Text('已退出同步账号'));
  }

  Future<void> _runSync({bool fullResync = false}) async {
    final report = await widget.controller.syncNow(fullResync: fullResync);
    if (!mounted) return;
    showFToast(
      context: context,
      title: Text(report.ok ? '云同步完成' : '云同步失败'),
      description: Text(report.message),
    );
  }

  String _formatSyncTime(String iso) {
    if (iso.trim().isEmpty) return '尚未同步';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.controller.settings;
    final loggedIn = widget.controller.isPbLoggedIn;
    final syncing = widget.controller.isSyncing;
    final progress = widget.controller.syncProgress;
    final lastReport = widget.controller.lastSyncReport;
    final lastError = widget.controller.lastSyncError;
    final compact = LxScope.of(context).compact;
    final gap = compact ? 12.0 : 16.0;

    final cards = <Widget>[
      _FormCard(
        title: 'PocketBase 服务器',
        description: '使用自建 PocketBase 实例进行跨设备增量同步（对话、翻译、生词、卡片与配置）',
        children: [
          FTextField(
            control: FTextFieldControl.managed(controller: _urlCtrl),
            label: _fieldLabel(context, '服务器地址'),
            hint: PocketBaseClient.defaultBaseUrl,
          ),
          if (_testResult != null)
            _ResultBanner(
              tone: _testResult!.ok ? _Tone.success : _Tone.danger,
              label: _testResult!.ok ? '可用' : '失败',
              message: _testResult!.message,
            ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _testing ? null : _testConnection,
                prefix: _testing
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.plug, size: 15),
                child: Text(_testing ? '测试中...' : '测试连接'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveServerUrl,
              prefix: const Icon(FIcons.check, size: 15),
              child: const Text('保存地址'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: '同步账号',
        description: loggedIn
            ? '当前设备已绑定云端账号，数据仅在同账号设备间同步'
            : '登录已有账号或注册新账号以开启云端同步',
        children: [
          if (loggedIn) ...[
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        settings.pbEmail.isEmpty
                            ? settings.pbUserId
                            : settings.pbEmail,
                        style: _ts(context, size: 14, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      _help(context, 'User ID: ${settings.pbUserId}'),
                    ],
                  ),
                ),
                const _StatusPill(label: '已登录', tone: _Tone.success),
              ],
            ),
            _ActionRow(
              secondary: const [],
              primary: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: syncing ? null : _logout,
                prefix: const Icon(FIcons.logOut, size: 15),
                child: const Text('退出登录'),
              ),
            ),
          ] else ...[
            FTextField(
              control: FTextFieldControl.managed(controller: _emailCtrl),
              label: _fieldLabel(context, '邮箱'),
              hint: 'lingox@lingox.local',
              keyboardType: TextInputType.emailAddress,
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: FTextField(
                    control: FTextFieldControl.managed(
                      controller: _passwordCtrl,
                    ),
                    label: _fieldLabel(context, '密码'),
                    hint: '至少 8 位字符',
                    obscureText: _obscurePassword,
                  ),
                ),
                const SizedBox(width: 8),
                LxIconAction(
                  icon: _obscurePassword ? FIcons.eye : FIcons.eyeOff,
                  tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                  onPress: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ],
            ),
            if (_authResult != null)
              _ResultBanner(
                tone: _authResult!.ok ? _Tone.success : _Tone.danger,
                label: _authResult!.ok ? '成功' : '失败',
                message: _authResult!.message,
              ),
            _ActionRow(
              secondary: [
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  onPress: _authing
                      ? null
                      : () => _authenticate(register: true),
                  child: const Text('注册并登录'),
                ),
              ],
              primary: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _authing ? null : () => _authenticate(register: false),
                prefix: _authing
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.logIn, size: 15),
                child: Text(_authing ? '登录中...' : '登录'),
              ),
            ),
          ],
        ],
      ),
      _FormCard(
        title: '同步设置与状态',
        description:
            '本地修改后约 2 秒自动上传；其他设备前台每约 60 秒拉取一次、切回前台时立即同步（后台不拉取），冲突按时间戳自动合并',
        children: [
          FSwitch(
            label: const Text('自动同步（启动与数据变更后）'),
            value: settings.pbAutoSync,
            onChange: (v) => widget.controller.updateSettings(
              settings.copyWith(pbAutoSync: v),
            ),
          ),
          FSwitch(
            label: const Text('同步偏好与 AI / 墨墨配置'),
            value: settings.pbSyncSettings,
            onChange: (v) => widget.controller.updateSettings(
              settings.copyWith(pbSyncSettings: v),
            ),
          ),
          _help(context, '上次同步时间：${_formatSyncTime(settings.pbLastSyncAt)}'),
          if (lastError != null && lastError.isNotEmpty)
            _ResultBanner(tone: _Tone.danger, label: '同步异常', message: lastError)
          else if (lastReport != null && lastReport.ok)
            _ResultBanner(
              tone: _Tone.success,
              label: '已同步',
              message: lastReport.message,
            ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: (!loggedIn || syncing)
                    ? null
                    : () => _runSync(fullResync: true),
                prefix: const Icon(FIcons.database, size: 15),
                child: const Text('全量重新同步'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: (!loggedIn || syncing) ? null : () => _runSync(),
              prefix: syncing
                  ? const FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    )
                  : const Icon(FIcons.refreshCw, size: 15),
              child: Text(syncing ? (progress?.label ?? '同步中...') : '立即同步'),
            ),
          ),
        ],
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          cards[i],
        ],
      ],
    );
  }
}
