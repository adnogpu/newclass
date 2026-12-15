import 'package:material_ui/material_ui.dart';

class CampusMapPage extends StatefulWidget {
  const CampusMapPage({super.key});

  @override
  State<CampusMapPage> createState() => _CampusMapPageState();
}

class _CampusMapPageState extends State<CampusMapPage> {
  int _reset = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('校园地图'),
      actions: [
        IconButton(
          tooltip: '复位',
          icon: const Icon(Icons.zoom_out_map),
          onPressed: () => setState(() => _reset++),
        ),
      ],
    ),
    body: SafeArea(
      child: SizedBox.expand(
        child: InteractiveViewer(
          key: ValueKey((MediaQuery.sizeOf(context), _reset)),
          minScale: 1,
          maxScale: 6,
          child: Image.asset('assets/campus_map.webp', fit: BoxFit.contain),
        ),
      ),
    ),
  );
}
