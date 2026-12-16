import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String kUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

// ---------------------------------------------------------------------------
// Petits scripts JavaScript exécutés dans les pages (la logique est en Dart)
// ---------------------------------------------------------------------------

// Équivalent de trouverBouton() de content.js
const String _jsTrouverFn = r'''
function trouver(txt) {
  var els = document.querySelectorAll("button, a, [role='button'], [role='link']");
  for (var i = 0; i < els.length; i++) {
    var el = els[i];
    var contenu = (el.innerText || "").toLowerCase();
    if (contenu.indexOf(txt.toLowerCase()) !== -1 &&
        el.getClientRects().length > 0 && !el.disabled) {
      return el;
    }
  }
  return null;
}
''';

String _jsExiste(String txt) =>
    '(function(){ $_jsTrouverFn return trouver(${jsonEncode(txt)}) !== null; })()';

String _jsScroll(String txt) =>
    '(function(){ $_jsTrouverFn var b = trouver(${jsonEncode(txt)}); '
    'if (b) { b.scrollIntoView({behavior:"smooth", block:"center"}); } return true; })()';

String _jsClick(String txt) =>
    '(function(){ $_jsTrouverFn var b = trouver(${jsonEncode(txt)}); '
    'if (b) { b.click(); return true; } return false; })()';

// Liens Instagram présents sur la page PR Social
const String _jsLiens = r'''
(function(){
  var r = [];
  var a = document.querySelectorAll("a[href]");
  for (var i = 0; i < a.length; i++) {
    if (/instagram\.com/i.test(a[i].href)) r.push(a[i].href);
  }
  return JSON.stringify(r);
})()
''';

// Équivalent de instagram.js : cherche (et clique si demandé) le bouton Suivre
String _jsInstagram(bool cliquer) => '''
(function(){
  var SUIVRE = ["suivre","follow","suivre en retour","follow back"];
  var DEJA = ["suivi(e)","suivi","suivie","abonné","abonné(e)","abonnée",
              "following","demandé","demandée","requested"];
  function chercher(liste){
    var els = document.querySelectorAll("button, div[role='button']");
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      var t = (el.innerText || "").trim().toLowerCase();
      if (el.getClientRects().length > 0 && liste.indexOf(t) !== -1) return el;
    }
    return null;
  }
  if (chercher(DEJA) && !chercher(SUIVRE)) return "deja";
  var b = chercher(SUIVRE);
  if (b) { ${cliquer ? 'b.click();' : ''} return "follow"; }
  return "none";
})()
''';

// Décode le résultat renvoyé par runJavaScriptReturningResult (Android)
String _texte(Object r) {
  var s = r.toString();
  if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
    try {
      s = jsonDecode(s) as String;
    } catch (_) {}
  }
  return s;
}

Future<void> _pause(int ms) => Future.delayed(Duration(milliseconds: ms));

// ---------------------------------------------------------------------------

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'PR Social Assistant',
      home: AssistantPage(),
    );
  }
}

class AssistantPage extends StatefulWidget {
  const AssistantPage({super.key});

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  late final WebViewController _pr; // PR Social
  late final WebViewController _ig; // Instagram

  bool _running = false;
  bool _stopped = false;
  bool _autoMode = false; // Instagram ouvert par l'assistant
  bool _waitingConfirm = false; // on attend la fin de l'action Instagram
  bool _igVisible = false;
  bool _igPageChargee = false;
  int _compteur = 0;
  Completer<bool>? _confirmCompleter;

  NavigationDecision _filtrer(NavigationRequest r) {
    final s = Uri.tryParse(r.url)?.scheme ?? '';
    final ok = s == 'http' || s == 'https' || s == 'about';
    return ok ? NavigationDecision.navigate : NavigationDecision.prevent;
  }

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable(); // écran allumé pendant l'utilisation

    _pr = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(kUserAgent)
      ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: _filtrer))
      ..loadRequest(Uri.parse('https://pr.social/'));

    _ig = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(kUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _filtrer,
          onPageFinished: (url) {
            if (url != 'about:blank') _igPageChargee = true;
          },
        ),
      )
      ..loadRequest(Uri.parse('https://www.instagram.com/'));
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    super.dispose();
  }

  // ------------------------------------------------------------------------
  // Outils PR Social (équivalents de trouverBouton / attendreBouton / cliquerBouton)
  // ------------------------------------------------------------------------

  Future<bool> _existe(String txt) async {
    try {
      final r = await _pr.runJavaScriptReturningResult(_jsExiste(txt));
      return r.toString() == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<bool> _attendreBouton(String txt, {int timeoutMs = 20000}) async {
    final debut = DateTime.now();
    while (DateTime.now().difference(debut).inMilliseconds < timeoutMs) {
      if (_stopped) return false;
      if (await _existe(txt)) return true;
      await _pause(500);
    }
    return false;
  }

  Future<bool> _cliquer(String txt, {int timeoutMs = 20000}) async {
    if (!await _attendreBouton(txt, timeoutMs: timeoutMs)) return false;
    if (_stopped) return false;
    try {
      await _pr.runJavaScript(_jsScroll(txt));
      await _pause(500);
      if (_stopped) return false;
      final r = await _pr.runJavaScriptReturningResult(_jsClick(txt));
      debugPrint('Clic effectué : $txt');
      return r.toString() == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> _liensInstagram() async {
    try {
      final r = await _pr.runJavaScriptReturningResult(_jsLiens);
      return (jsonDecode(_texte(r)) as List).cast<String>();
    } catch (_) {
      return <String>[];
    }
  }

  // ------------------------------------------------------------------------
  // Une tâche. Retourne : "ok" | "passee" | "aucune" | "echec" | "stop"
  // ------------------------------------------------------------------------

  Future<String> _traiterTache() async {
    final avant = (await _liensInstagram()).toSet();

    // 1. Commencer
    final commence = await _cliquer('commencer');
    if (_stopped) return 'stop';
    if (!commence) return 'aucune';

    await _pause(2000);
    if (_stopped) return 'stop';

    // 2. Lien Instagram (de préférence un lien apparu après le clic)
    final tous = await _liensInstagram();
    String? instagramUrl;
    for (final l in tous) {
      if (!avant.contains(l)) {
        instagramUrl = l;
        break;
      }
    }
    instagramUrl ??= tous.isNotEmpty ? tous.first : null;

    if (instagramUrl == null) {
      // Pas de lien Instagram : tâche suivante
      debugPrint('Aucun lien Instagram, tâche suivante.');
      final suivante = await _cliquer('suivante', timeoutMs: 8000);
      if (_stopped) return 'stop';
      return suivante ? 'passee' : 'echec';
    }

    // 3 + 4. Ouvrir Instagram (clic sur Suivre automatique) et attendre la fin
    _confirmCompleter = Completer<bool>();
    await _ouvrirInstagram(instagramUrl);
    final ok = await _confirmCompleter!.future;
    _confirmCompleter = null;
    if (!ok || _stopped) return 'stop';

    // 5. Vérifier mon abonnement
    final verif = await _cliquer('vérifier mon abonnement');
    if (_stopped) return 'stop';
    if (!verif) return 'echec';

    await _pause(3000);
    if (_stopped) return 'stop';

    // 6. Tâche suivante
    final suivante = await _cliquer('suivante', timeoutMs: 20000);
    if (_stopped) return 'stop';
    if (!suivante) debugPrint("Bouton 'tâche suivante' introuvable, on continue.");

    await _pause(2000);
    return 'ok';
  }

  // ------------------------------------------------------------------------
  // Boucle sans limite
  // ------------------------------------------------------------------------

  Future<void> _demarrer() async {
    if (_running) return;
    _running = true;
    _stopped = false;
    _compteur = 0;
    if (mounted) setState(() {});
    var echecs = 0;

    try {
      while (!_stopped) {
        debugPrint('Tâche n°${_compteur + 1}');
        final res = await _traiterTache();

        if (res == 'stop') break;
        if (res == 'aucune') {
          debugPrint('Plus aucune tâche. Terminé : $_compteur');
          break;
        }
        if (res == 'ok') {
          _compteur++;
          echecs = 0;
        } else if (res == 'passee') {
          echecs = 0;
        } else {
          echecs++;
          if (echecs >= 3) {
            debugPrint("3 échecs d'affilée, arrêt.");
            break;
          }
        }
        await _pause(2000);
      }
    } catch (e) {
      debugPrint('Erreur : $e');
    } finally {
      _running = false;
      if (mounted) setState(() {});
    }
  }

  void _arreter() {
    _stopped = true;
    _autoMode = false;
    _waitingConfirm = false;
    final c = _confirmCompleter;
    if (c != null && !c.isCompleted) c.complete(false);
  }

  // ------------------------------------------------------------------------
  // Instagram
  // ------------------------------------------------------------------------

  Future<void> _ouvrirInstagram(String url) async {
    _autoMode = true;
    _waitingConfirm = true;
    _igPageChargee = false;
    await _ig.loadRequest(Uri.parse(url));
    unawaited(_agirInstagram());
  }

  Future<void> _agirInstagram() async {
    // Attendre le chargement de la page (25 s max)
    var t0 = DateTime.now();
    while (!_igPageChargee && DateTime.now().difference(t0).inSeconds < 25) {
      if (!_autoMode) return;
      await _pause(300);
    }

    // Chercher le bouton Suivre (20 s max)
    t0 = DateTime.now();
    var clique = false;
    var deja = false;
    while (DateTime.now().difference(t0).inSeconds < 20) {
      if (!_autoMode) return;
      var etat = 'none';
      try {
        etat = _texte(await _ig.runJavaScriptReturningResult(_jsInstagram(false)));
      } catch (_) {}

      if (etat == 'deja') {
        deja = true;
        break;
      }
      if (etat == 'follow') {
        await _pause(800);
        try {
          await _ig.runJavaScriptReturningResult(_jsInstagram(true));
        } catch (_) {}
        clique = true;
        await _pause(3000); // laisser Instagram enregistrer l'abonnement
        break;
      }
      await _pause(500);
    }

    if (!_autoMode) return;
    if (clique || deja) {
      _confirmer();
    } else {
      _echecInstagram();
    }
  }

  // Action terminée (équivaut à fermer l'onglet Instagram)
  void _confirmer() {
    if (!_waitingConfirm) return;
    _waitingConfirm = false;
    _autoMode = false;
    if (mounted) setState(() => _igVisible = false);
    _ig.loadRequest(Uri.parse('about:blank'));
    final c = _confirmCompleter;
    if (c != null && !c.isCompleted) c.complete(true);
  }

  void _echecInstagram() {
    _autoMode = false;
    if (!mounted) return;
    setState(() => _igVisible = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Fais l'action toi-même sur Instagram, puis appuie sur IG."),
      ),
    );
  }

  // Bouton IG : afficher / masquer Instagram (connexion), ou confirmer
  void _clicIg() {
    if (_igVisible) {
      if (_waitingConfirm) {
        _confirmer();
      } else {
        setState(() => _igVisible = false);
      }
    } else {
      setState(() => _igVisible = true);
    }
  }

  // ------------------------------------------------------------------------
  // Interface : les deux WebView + deux boutons ronds
  // ------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final prView = WebViewWidget(key: const ValueKey('pr'), controller: _pr);
    final igView = WebViewWidget(key: const ValueKey('ig'), controller: _ig);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_igVisible) {
          _clicIg();
        } else if (await _pr.canGoBack()) {
          await _pr.goBack();
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // La vue affichée est celle placée en dernier
              ...(_igVisible ? [prView, igView] : [igView, prView]),
              Positioned(
                right: 16,
                bottom: 20,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FloatingActionButton.small(
                      heroTag: null,
                      backgroundColor: const Color(0xFF7C3AED),
                      foregroundColor: Colors.white,
                      onPressed: _clicIg,
                      child: const Text('IG'),
                    ),
                    const SizedBox(height: 12),
                    FloatingActionButton(
                      heroTag: null,
                      backgroundColor: _running
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      onPressed: _running ? _arreter : _demarrer,
                      child: Icon(_running ? Icons.stop : Icons.play_arrow),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
