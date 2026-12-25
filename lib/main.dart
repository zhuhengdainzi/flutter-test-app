import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const TestApp());
}

class TestApp extends StatelessWidget {
  const TestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '测试程序',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [const CounterPage(), const FeaturePage(), const AboutPage()];
    final titles = ['首页', '功能测试', '关于'];
    return Scaffold(
      appBar: AppBar(
        title: Text('测试程序 · ${titles[_tab]}'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: '首页'),
          NavigationDestination(icon: Icon(Icons.widgets), label: '功能'),
          NavigationDestination(icon: Icon(Icons.info), label: '关于'),
        ],
      ),
    );
  }
}

class CounterPage extends StatefulWidget {
  const CounterPage({super.key});

  @override
  State<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<CounterPage> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.rocket_launch, size: 72, color: Colors.teal),
          const SizedBox(height: 16),
          const Text('你好，这是第一个 Flutter 测试程序',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text('点下面的按钮试试，数字会变大', style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 32),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (child, anim) =>
                ScaleTransition(scale: anim, child: child),
            child: Text('$_count',
                key: ValueKey(_count),
                style: const TextStyle(
                    fontSize: 64,
                    fontWeight: FontWeight.bold,
                    color: Colors.teal)),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: () => setState(() => _count++),
                icon: const Icon(Icons.add),
                label: const Text('点我 +1'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => setState(() => _count = 0),
                icon: const Icon(Icons.refresh),
                label: const Text('清零'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class FeaturePage extends StatefulWidget {
  const FeaturePage({super.key});

  @override
  State<FeaturePage> createState() => _FeaturePageState();
}

class _FeaturePageState extends State<FeaturePage> {
  bool _switchOn = true;
  double _slider = 50;
  final List<String> _items = ['第一条记录', '第二条记录', '第三条记录'];

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: SwitchListTile(
            title: const Text('开关测试'),
            subtitle: Text(_switchOn ? '当前：开' : '当前：关'),
            value: _switchOn,
            onChanged: (v) => setState(() => _switchOn = v),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('滑杆测试：${_slider.round()}'),
                Slider(
                  value: _slider,
                  min: 0,
                  max: 100,
                  divisions: 20,
                  label: '${_slider.round()}',
                  onChanged: (v) => setState(() => _slider = v),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text('列表测试'),
                trailing: IconButton(
                  icon: const Icon(Icons.add_circle, color: Colors.teal),
                  onPressed: () =>
                      setState(() => _items.add('新记录 ${_items.length + 1}')),
                ),
              ),
              const Divider(height: 1),
              for (var i = 0; i < _items.length; i++)
                ListTile(
                  leading: CircleAvatar(child: Text('${i + 1}')),
                  title: Text(_items[i]),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _items.removeAt(i)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('弹窗测试'),
              content: const Text('弹窗能正常弹出，说明程序运行正常。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('知道了')),
              ],
            ),
          ),
          icon: const Icon(Icons.open_in_new),
          label: const Text('点我弹个窗'),
        ),
      ],
    );
  }
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: const [
        Card(
          child: ListTile(
            leading: Icon(Icons.phone_iphone, color: Colors.teal),
            title: Text('测试程序 v1.0'),
            subtitle: Text('用 Flutter 写的，一套代码跑 iPhone 和安卓'),
          ),
        ),
        SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: Icon(Icons.lightbulb_outline, color: Colors.teal),
            title: Text('接下来'),
            subtitle: Text('你出思路，我写代码。想做什么功能，直接告诉我就行。'),
          ),
        ),
      ],
    );
  }
}
