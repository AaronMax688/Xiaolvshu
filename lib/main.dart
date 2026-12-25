import 'package:material_ui/material_ui.dart';

import 'core/app_container.dart';
import 'ui/pages/home_shell.dart';
import 'ui/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const XiaolvshuBootstrapApp());
}

/// 启动装配外壳：显式异步初始化 AppContainer（出错时提供清晰报错与重试入口）
class XiaolvshuBootstrapApp extends StatefulWidget {
  final AppContainer? injectedContainer;

  const XiaolvshuBootstrapApp({super.key, this.injectedContainer});

  @override
  State<XiaolvshuBootstrapApp> createState() => _XiaolvshuBootstrapAppState();
}

class _XiaolvshuBootstrapAppState extends State<XiaolvshuBootstrapApp> {
  AppContainer? _container;
  String? _bootError;

  @override
  void initState() {
    super.initState();
    if (widget.injectedContainer != null) {
      _container = widget.injectedContainer;
    } else {
      _boot();
    }
  }

  Future<void> _boot() async {
    setState(() => _bootError = null);
    try {
      final c = await AppContainer.bootstrap();
      if (!mounted) return;
      setState(() => _container = c);
    } catch (e) {
      if (!mounted) return;
      setState(() => _bootError = '效率书本地数据库初始化失败：$e');
    }
  }

  @override
  void dispose() {
    if (widget.injectedContainer == null) {
      _container?.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '效率书',
      debugShowCheckedModeBanner: false,
      theme: XiaolvshuTheme.light(),
      home: _buildHome(),
    );
  }

  Widget _buildHome() {
    if (_bootError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.red),
                const SizedBox(height: 12),
                Text(_bootError!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: _boot, child: const Text('重试启动')),
              ],
            ),
          ),
        ),
      );
    }
    if (_container == null) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.menu_book_rounded, size: 52, color: XiaolvshuTheme.brandGreen),
              SizedBox(height: 14),
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('正在加载效率书端侧内核...', style: TextStyle(color: Color(0xFF4B5563))),
            ],
          ),
        ),
      );
    }
    return HomeShell(container: _container!);
  }
}
