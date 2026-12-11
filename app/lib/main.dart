import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(const App());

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
    final o = jsonDecode(await rootBundle.loadString('assets/offers.json'));
    final b = jsonDecode(await rootBundle.loadString('assets/bins.json'));
    setState(() {
      offers = (o['offers'] as List).map((e) => Offer(e as Map<String, dynamic>)).toList();
      platforms = Map<String, dynamic>.from(o['platforms']);
      updated = o['updated'] ?? '';
      bins = Map<String, dynamic>.from(b);
    });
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
    final list = offers.where(matches).toList()..sort((a, b) => b.saving(amt).compareTo(a.saving(amt)));
    final banks = {...offers.map((o) => o.bank).whereType<String>(), if (bank != null) bank!}.toList()..sort();
    final best = list.isNotEmpty && list.first.saving(amt) > 0 ? list.first : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Movie Offer Finder')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: cardCtl,
          keyboardType: TextInputType.number,
          maxLength: 8,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'First 6 to 8 digits of your card',
            helperText: 'Never enter the full card number',
            border: OutlineInputBorder(),
          ),
          onChanged: onCard,
        ),
        if (cardCtl.text.length >= 6 && !detected)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Bank not found in BIN data. Pick it below.', style: TextStyle(color: Colors.orange)),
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
          const Padding(padding: EdgeInsets.all(24), child: Text('Enter a card prefix or UPI ID to see offers.')),
        if (hasInput && list.isEmpty)
          const Padding(padding: EdgeInsets.all(24), child: Text('No matching offers found.')),
        for (final o in list) offerCard(o, amt),
        const SizedBox(height: 16),
        Text('Offers data updated: $updated. Not affiliated with BookMyShow or District.',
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
