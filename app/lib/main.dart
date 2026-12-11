import 'dart:convert';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(const App());

const offersUrl = String.fromEnvironment('OFFERS_URL');

const bankMap = [
  ['HDFC', 'HDFC'], ['ICICI', 'ICICI'], ['STATE BANK', 'SBI'], ['SBI', 'SBI'], ['AXIS', 'Axis'],
  ['KOTAK', 'Kotak'], ['INDUSIND', 'IndusInd'], ['YES BANK', 'Yes Bank'], ['IDFC', 'IDFC'],
  ['BANK OF BARODA', 'Bank of Baroda'], ['PUNJAB NATIONAL', 'PNB'], ['RBL', 'RBL'], ['AU SMALL', 'AU'],
  ['FEDERAL', 'Federal'], ['CANARA', 'Canara'], ['AMERICAN EXPRESS', 'American Express'],
];

String? normBank(String? n) {
  if (n == null || n.trim().isEmpty) return null;
  final u = n.toUpperCase();
  for (final e in bankMap) {
    if (u.contains(e[0])) return e[1];
  }
  return n.trim();
}

Future<Map<String, dynamic>?> lookupOnline(String bin6) async {
  try {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    final req = await c.getUrl(Uri.parse('https://lookup.binlist.net/$bin6'));
    req.headers.set('Accept-Version', '3');
    final r = await req.close().timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) {
      c.close();
      return null;
    }
    final j = jsonDecode(await r.transform(utf8.decoder).join());
    c.close();
    return Map<String, dynamic>.from(j);
  } catch (_) {
    return null;
  }
}

bool luhn(String d) {
  var sum = 0;
  var alt = false;
  for (var i = d.length - 1; i >= 0; i--) {
    var n = int.parse(d[i]);
    if (alt) {
      n *= 2;
      if (n > 9) n -= 9;
    }
    sum += n;
    alt = !alt;
  }
  return sum % 10 == 0;
}

// Finds a valid card number in OCR text and returns ONLY its first 8 digits.
String? cardPrefixFrom(String text) {
  for (final m in RegExp(r'(?:\d[ \-]?){13,19}').allMatches(text)) {
    final d = m.group(0)!.replaceAll(RegExp(r'\D'), '');
    for (final len in const [16, 15, 19, 14, 13]) {
      if (d.length >= len && luhn(d.substring(0, len))) return d.substring(0, 8);
    }
  }
  return null;
}

const upiHandles = {
  'ybl': 'PhonePe', 'ibl': 'PhonePe', 'axl': 'PhonePe',
  'okaxis': 'Google Pay', 'okhdfcbank': 'Google Pay', 'okicici': 'Google Pay', 'oksbi': 'Google Pay',
  'paytm': 'Paytm', 'ptyes': 'Paytm', 'pthdfc': 'Paytm', 'ptsbi': 'Paytm', 'ptaxis': 'Paytm',
  'apl': 'Amazon Pay', 'yapl': 'Amazon Pay', 'upi': 'BHIM',
};
const upiAppNames = ['PhonePe', 'Google Pay', 'Paytm', 'Amazon Pay', 'BHIM'];
const cardTypes = ['credit', 'debit'];

String? networkOf(String d) {
  if (d.isEmpty) return null;
  if (d.startsWith('4')) return 'Visa';
  if (d.startsWith('508')) return 'RuPay';
  if (d.length >= 2) {
    final p = int.parse(d.substring(0, 2));
    if (p >= 51 && p <= 55) return 'Mastercard';
    if (p == 34 || p == 37) return 'Amex';
    if (p == 60 || p == 65 || p == 81 || p == 82) return 'RuPay';
  }
  if (d.length >= 4) {
    final p = int.parse(d.substring(0, 4));
    if (p >= 2221 && p <= 2720) return 'Mastercard';
  }
  return null;
}

class Offer {
  final String platform, title, terms, verified, validTill, discountType, cardType;
  final String? bank, network, upiApp, url;
  final double value, minAmount;
  final double? maxDiscount;
  Offer(Map<String, dynamic> j)
      : platform = j['platform'],
        title = j['title'],
        terms = j['terms'] ?? '',
        verified = j['last_verified'] ?? 'unknown',
        validTill = j['valid_till'] ?? '',
        discountType = j['discount_type'] ?? 'flat',
        cardType = j['card_type'] ?? 'any',
        bank = j['bank'],
        network = j['network'],
        upiApp = j['upi_app'],
        url = j['source_url'],
        value = ((j['value'] ?? 0) as num).toDouble(),
        minAmount = ((j['min_amount'] ?? 0) as num).toDouble(),
        maxDiscount = j['max_discount'] == null ? null : (j['max_discount'] as num).toDouble();

  bool get expired {
    final d = DateTime.tryParse(validTill);
    return d != null && DateTime.now().isAfter(d.add(const Duration(days: 1)));
  }

  double saving(double amt) {
    if (amt < minAmount) return 0;
    var d = discountType == 'percent' ? amt * value / 100 : value;
    if (maxDiscount != null && d > maxDiscount!) d = maxDiscount!;
    return d;
  }
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Movie Offer Finder',
        theme: ThemeData(colorSchemeSeed: Colors.deepPurple, useMaterial3: true),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List<Offer> offers = [];
  Map<String, dynamic> platforms = {}, bins = {};
  String updated = '';
  bool liveData = false;
  final asked = <String>{};
  final cardCtl = TextEditingController();
  final upiCtl = TextEditingController();
  final amtCtl = TextEditingController(text: '500');
  String? bank, cardType, network, upiApp;
  bool detected = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    Map<String, dynamic>? remote;
    if (offersUrl.isNotEmpty) {
      try {
        final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
        final r = await (await c.getUrl(Uri.parse(offersUrl))).close().timeout(const Duration(seconds: 12));
        if (r.statusCode == 200) remote = jsonDecode(await r.transform(utf8.decoder).join());
        c.close();
      } catch (_) {}
    }
    final Map<String, dynamic> o = remote ?? jsonDecode(await rootBundle.loadString('assets/offers.json'));
    final b = jsonDecode(await rootBundle.loadString('assets/bins.json'));
    setState(() {
      liveData = remote != null;
      offers = (o['offers'] as List).map((e) => Offer(e as Map<String, dynamic>)).toList();
      platforms = Map<String, dynamic>.from(o['platforms']);
      updated = o['updated'] ?? '';
      bins = Map<String, dynamic>.from(b);
    });
  }

  Future<void> scanCard() async {
    final shot = await ImagePicker().pickImage(source: ImageSource.camera);
    if (shot == null) return;
    final rec = TextRecognizer();
    String? prefix;
    try {
      final res = await rec.processImage(InputImage.fromFilePath(shot.path));
      prefix = cardPrefixFrom(res.text);
    } catch (_) {
    } finally {
      rec.close();
      try {
        File(shot.path).deleteSync();
      } catch (_) {}
    }
    if (!mounted) return;
    if (prefix == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not read the card number. Retake in good light or type the first 6 digits.')));
      return;
    }
    cardCtl.text = prefix;
    onCard(prefix);
  }

  void onCard(String d) {
    final key8 = d.length >= 8 ? d.substring(0, 8) : null;
    final key6 = d.length >= 6 ? d.substring(0, 6) : null;
    final hit = (key8 != null ? bins[key8] : null) ?? (key6 != null ? bins[key6] : null);
    setState(() {
      network = networkOf(d);
      if (hit != null) {
        bank = hit['bank'];
        cardType = hit['type'];
        network = hit['network'] ?? network;
        detected = true;
      } else {
        detected = false;
      }
    });
    if (!detected && d.length >= 6) {
      final key = d.substring(0, 6);
      if (asked.add(key)) {
        lookupOnline(key).then((j) {
          if (j == null || !mounted || !cardCtl.text.startsWith(key)) return;
          final b = normBank(j['bank'] is Map ? j['bank']['name'] : null);
          final t = j['type'];
          if (b == null && t == null) return;
          setState(() {
            if (b != null) bank = b;
            if (t == 'credit' || t == 'debit') cardType = t;
            detected = b != null;
          });
        });
      }
    }
  }

  void onUpi(String v) {
    final i = v.indexOf('@');
    final handle = i >= 0 ? v.substring(i + 1).trim().toLowerCase() : '';
    setState(() => upiApp = upiHandles[handle] ?? (handle.isEmpty ? upiApp : null));
  }

  bool matches(Offer o) {
    if (o.expired) return false;
    if (o.upiApp != null) return o.upiApp == upiApp;
    if (o.bank != null && o.bank != bank) return false;
    if (o.cardType != 'any' && o.cardType != cardType) return false;
    if (o.network != null && o.network != network) return false;
    return true;
  }

  Future<void> open(String platform, [String? url]) async {
    final u = url ?? platforms[platform]?['url'];
    if (u != null) await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final amt = double.tryParse(amtCtl.text) ?? 0;
    final hasInput = bank != null || cardType != null || network != null || upiApp != null;
    final list = offers.where((o) => hasInput ? matches(o) : !o.expired).toList()..sort((a, b) => b.saving(amt).compareTo(a.saving(amt)));
    final banks = {...offers.map((o) => o.bank).whereType<String>(), if (bank != null) bank!}.toList()..sort();
    final best = list.isNotEmpty && list.first.saving(amt) > 0 ? list.first : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Movie Offer Finder'), actions: [
        IconButton(icon: const Icon(Icons.refresh), tooltip: 'Refresh offers', onPressed: load),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: cardCtl,
          keyboardType: TextInputType.number,
          maxLength: 8,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'First 6 to 8 digits of your card',
            helperText: 'Scan or type. Only 8 digits are kept; the photo is deleted.',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(icon: const Icon(Icons.photo_camera), tooltip: 'Scan card', onPressed: scanCard),
          ),
          onChanged: onCard,
        ),
        if (cardCtl.text.length >= 6 && !detected && bank == null)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Network detected, but the bank is unknown. Select your bank and card type below.', style: TextStyle(color: Colors.orange)),
          ),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (network != null) Chip(label: Text(network!)),
          SizedBox(
            width: 150,
            child: DropdownButtonFormField<String>(
              value: banks.contains(bank) ? bank : null,
              hint: const Text('Bank'),
              isExpanded: true,
              items: banks.map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
              onChanged: (v) => setState(() => bank = v),
            ),
          ),
          SizedBox(
            width: 130,
            child: DropdownButtonFormField<String>(
              value: cardType,
              hint: const Text('Type'),
              items: cardTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
              onChanged: (v) => setState(() => cardType = v),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        TextField(
          controller: upiCtl,
          decoration: const InputDecoration(labelText: 'UPI ID (e.g. name@ybl)', border: OutlineInputBorder()),
          onChanged: onUpi,
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final a in upiAppNames)
            ChoiceChip(
              label: Text(a),
              selected: upiApp == a,
              onSelected: (s) => setState(() => upiApp = s ? a : null),
            ),
        ]),
        if (upiCtl.text.contains('@') && upiApp == null)
          const Text('Unknown UPI handle. Pick your app above.', style: TextStyle(color: Colors.orange)),
        const SizedBox(height: 16),
        TextField(
          controller: amtCtl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'Ticket total (Rs)', border: OutlineInputBorder()),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        if (best != null)
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: ListTile(
              leading: const Icon(Icons.star),
              title: Text('Best: ${platforms[best.platform]?['name']} saves Rs ${best.saving(amt).toStringAsFixed(0)}'),
              subtitle: const Text('Convenience fees are not included. Confirm at checkout.'),
            ),
          ),
        if (!hasInput)
          const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Showing all offers. Enter your card or UPI ID to filter.')),
        if (hasInput && list.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No offers for this card yet. Select your bank and card type (credit/debit) above, or pick your UPI app.')),
        for (final o in list) offerCard(o, amt),
        const SizedBox(height: 16),
        Text('${liveData ? 'Live offers' : 'Offline copy'}, updated $updated. Not affiliated with BookMyShow or District.',
            style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }

  Widget offerCard(Offer o, double amt) {
    final s = o.saving(amt);
    return Card(
      child: ExpansionTile(
        title: Text(o.title),
        subtitle: Text('${platforms[o.platform]?['name'] ?? o.platform}  |  '
            '${s > 0 ? 'Saves Rs ${s.toStringAsFixed(0)}' : 'Needs min Rs ${o.minAmount.toStringAsFixed(0)}'}'),
        childrenPadding: const EdgeInsets.all(16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Terms & conditions', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(o.terms),
          const SizedBox(height: 8),
          Text('Valid till: ${o.validTill}   Last verified: ${o.verified}'),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => open(o.platform, o.url),
            icon: const Icon(Icons.open_in_new),
            label: Text('Open ${platforms[o.platform]?['name'] ?? ''}'),
          ),
        ],
      ),
    );
  }
}
