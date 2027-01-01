part of '../main.dart';

// --- MODULES MASQUÉS : le SuperAdmin choisit les modules que l'équipe voit.
// Il continue de voir lui-même les modules masqués ---

class ModulesMasquesPage extends StatefulWidget {
  final List<ErpModule> modules;
  // Le menu affiche aussi quels modules sont masqués.
  final VoidCallback onChanged;

  const ModulesMasquesPage({
    super.key,
    required this.modules,
    required this.onChanged,
  });

  @override
  State<ModulesMasquesPage> createState() => _ModulesMasquesPageState();
}

class _ModulesMasquesPageState extends State<ModulesMasquesPage> {
  // Module en cours d'enregistrement.
  String? _enCours;

  Future<void> _changer(String module, bool visible) async {
    setState(() => _enCours = module);
    final ok = await _persist(context, () async {
      _modulesMasques = await erpBackend.masquerModule(
        module,
        masque: !visible,
      );
    });
    if (!mounted) return;
    setState(() => _enCours = null);
    if (ok) widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    if (!estSuperAdmin(_currentUser?.role)) {
      return const ModulePlaceholderPage(
        title: 'Modules visibles',
        icon: Icons.lock_outline,
        moduleTitle: 'Gestion',
      );
    }
    final masques = widget.modules
        .where((m) => _modulesMasques.contains(m.title))
        .length;
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FD),
      appBar: AppBar(
        title: const Text('Modules visibles'),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF1A237E),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(
            primary: false,
            padding: const EdgeInsets.all(18),
            children: [
              const Text(
                'Éteignez un module pour le masquer à toute l’équipe, administrateurs compris. Vous seul continuez à le voir. Ses données et les droits de chacun sont gardés : rallumez-le pour tout retrouver.',
                style: TextStyle(color: Color(0xFF475467), height: 1.4),
              ),
              const SizedBox(height: 12),
              Text(
                '${widget.modules.length - masques} module(s) visible(s) • $masques masqué(s)',
                key: const ValueKey('modules-count'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              for (final module in widget.modules) _ligne(module),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ligne(ErpModule module) {
    final visible = !_modulesMasques.contains(module.title);
    return Card(
      child: SwitchListTile(
        key: ValueKey('module-visible-${module.title}'),
        secondary: Icon(
          visible ? module.icon : Icons.visibility_off_rounded,
          color: visible ? const Color(0xFF1A237E) : const Color(0xFF98A2B3),
        ),
        title: Text(
          module.title,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          visible
              ? module.items.map((i) => i.title).join(', ')
              : 'Masqué : vous seul le voyez',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        value: visible,
        onChanged: _enCours == null
            ? (value) => _changer(module.title, value)
            : null,
      ),
    );
  }
}
