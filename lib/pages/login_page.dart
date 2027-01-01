part of '../main.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = false;

  Future<void> _login() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final data = await erpBackend.login(_userCtrl.text, _passCtrl.text);
      if (!mounted) return;
      // Connexion réussie : le navigateur peut proposer d'enregistrer les identifiants.
      TextInput.finishAutofillContext();
      _loadErpData(data);
      unawaited(chargerPoliceSecours());
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => MainNavigationPage(
            userDisplayName: data.user.name,
            userRole: data.user.role,
            authorizedModules: data.user.accessModules,
          ),
        ),
      );
    } on ErpBackendException catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  InputDecoration _champ(String label, IconData icon, {Widget? suffixIcon}) =>
      InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFB9C3CF), width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _bleuNuit, width: 2),
        ),
      );

  Widget _formulaire() => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 360),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Espace gestion',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.bold,
            color: _bleuNuit,
          ),
        ),
        const SizedBox(height: 20),
        // Le navigateur propose d'enregistrer puis remplit
        // automatiquement l'identifiant et le mot de passe.
        AutofillGroup(
          child: Column(
            children: [
              TextField(
                controller: _userCtrl,
                autofillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                decoration: _champ('Utilisateur', Icons.person_outline),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _passCtrl,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _login(),
                decoration: _champ(
                  'Mot de passe',
                  Icons.lock_outline,
                  suffixIcon: IconButton(
                    tooltip: _obscure
                        ? 'Afficher le mot de passe'
                        : 'Masquer le mot de passe',
                    icon: Icon(
                      _obscure ? Icons.visibility_off : Icons.visibility,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 54,
          child: FilledButton(
            onPressed: _login,
            style: FilledButton.styleFrom(
              backgroundColor: _bleuNuit,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: _loading
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 3,
                    ),
                  )
                : const Text(
                    'Se connecter',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
          ),
        ),
      ],
    ),
  );

  // Formulaire, avec la mention en bas de l'écran ; défile si la place manque.
  Widget _zoneFormulaire({required double minHeight, required bool centre}) =>
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(0, minHeight)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Équilibre la mention pour centrer le formulaire.
              if (centre) const SizedBox(height: 16),
              _formulaire(),
              const Padding(
                padding: EdgeInsets.only(top: 20),
                child: Text(
                  mentionMld,
                  style: TextStyle(fontSize: 13, color: Color(0xFF4F5F71)),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ecran = MediaQuery.sizeOf(context);
    return Scaffold(
      backgroundColor: Colors.white,
      body: LayoutBuilder(
        builder: (context, zone) {
          if (zone.maxWidth >= 800) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Expanded(flex: 56, child: _ScenePort()),
                Expanded(
                  flex: 44,
                  child: Center(
                    child: SingleChildScrollView(
                      child: _zoneFormulaire(
                        minHeight: zone.maxHeight,
                        centre: true,
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          // Hauteur tirée de l'écran entier : elle ne bouge pas avec le clavier.
          final hauteurScene = ecran.height * 0.45;
          return SingleChildScrollView(
            child: Column(
              children: [
                SizedBox(
                  height: hauteurScene,
                  width: double.infinity,
                  child: const _ScenePort(),
                ),
                _zoneFormulaire(
                  minHeight: zone.maxHeight - hauteurScene,
                  centre: false,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

const _bleuNuit = Color(0xFF0B2341);

// Le logo au lever du soleil : ciel, mer et quai sont de simples aplats,
// seuls le navire et les camions (45 Ko) et le nom (9 Ko) sont des images.
class _ScenePort extends StatelessWidget {
  const _ScenePort();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Sylla Transit Dakar',
    image: true,
    child: LayoutBuilder(
      builder: (context, zone) {
        final largeur = math.min(zone.maxWidth * 0.88, zone.maxHeight * 1.25);
        final hauteur = largeur * 710 / 1390;
        final pied = zone.maxHeight * 0.235;
        final nom = largeur * 0.68;
        final hauteurNom = nom * 205 / 1360;

        Widget aplat(double height, Color color) => Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: height,
          child: ColoredBox(color: color),
        );
        Widget centre(double width, double bottom, Widget child) => Positioned(
          left: (zone.maxWidth - width) / 2,
          width: width,
          bottom: bottom,
          child: child,
        );

        return ColoredBox(
          color: const Color(0xFFFBD88A),
          child: Stack(
            children: [
              centre(
                largeur * 0.94,
                pied + hauteur * 0.235,
                AspectRatio(
                  aspectRatio: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3D2),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(largeur * 0.47),
                      ),
                    ),
                  ),
                ),
              ),
              aplat(pied + hauteur * 0.37, const Color(0xFF1B6A9C)),
              aplat(pied + hauteur * 0.19, _bleuNuit),
              centre(
                largeur,
                pied,
                Image.asset(
                  'assets/connexion_port.webp',
                  height: hauteur,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                ),
              ),
              centre(
                nom,
                (pied - hauteurNom) * 0.45,
                Image.asset(
                  'assets/connexion_nom.webp',
                  height: hauteurNom,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
