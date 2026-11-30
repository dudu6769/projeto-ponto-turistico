import 'dart:convert';
import 'dart:io';
import 'dart:math';

/* ---------- configuração ---------- */
final int porta = int.tryParse(Platform.environment['PORT'] ?? '') ?? 3000;
final String adminToken = Platform.environment['ADMIN_TOKEN'] ?? '';
final String raiz = File(Platform.script.toFilePath()).parent.parent.path;
final String pastaPublic = '$raiz${Platform.pathSeparator}public';
final String pastaData = '$raiz${Platform.pathSeparator}data';

/* ---------- "banco de dados" em arquivos JSON ---------- */
List<dynamic> ler(String nome) {
  final f = File('$pastaData${Platform.pathSeparator}$nome.json');
  if (!f.existsSync()) return [];
  try {
    return jsonDecode(f.readAsStringSync()) as List<dynamic>;
  } catch (_) {
    return [];
  }
}

void gravar(String nome, Map<String, dynamic> registro) {
  final caminho = '$pastaData${Platform.pathSeparator}$nome.json';
  final lista = ler(nome)..add(registro);
  final tmp = File('$caminho.tmp');
  tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(lista));
  tmp.renameSync(caminho);
}

String novoId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/* ---------- validação (mesmas regras do front, agora no servidor) ---------- */
final emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');
const ufs = [
  'AC','AL','AP','AM','BA','CE','DF','ES','GO','MA','MT','MS','MG','PA','PB',
  'PR','PE','PI','RJ','RN','RS','RO','RR','SC','SP','SE','TO'
];
const interesses = [
  'História e arquitetura',
  'Literatura de Jorge Amado',
  'Gastronomia',
  'Praias e passeios'
];

String txt(dynamic v, int max) {
  if (v is! String) return '';
  final t = v.trim();
  return t.length > max ? t.substring(0, max) : t;
}

String validaEmail(String v) {
  if (v.isEmpty) return 'Informe seu e-mail.';
  return emailRe.hasMatch(v) ? '' : 'Digite um e-mail válido, como nome@exemplo.com.';
}

typedef Resultado = (Map<String, dynamic> dados, Map<String, String> erros);

Resultado validaCadastro(Map<String, dynamic> b) {
  final d = <String, dynamic>{
    'nome': txt(b['nome'], 120),
    'nasc': txt(b['nasc'], 10),
    'tel': txt(b['tel'], 20),
    'email': txt(b['email'], 120),
    'cidade': txt(b['cidade'], 80),
    'uf': txt(b['uf'], 2),
    'interesse': txt(b['interesse'], 60),
  };
  final e = <String, String>{};

  final nome = d['nome'] as String;
  if (nome.isEmpty) {
    e['nome'] = 'Informe seu nome.';
  } else if (nome.length < 3 || !nome.contains(' ')) {
    e['nome'] = 'Digite nome e sobrenome.';
  }

  final nasc = d['nasc'] as String;
  if (nasc.isEmpty) {
    e['nasc'] = 'Informe sua data de nascimento.';
  } else {
    final dt = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(nasc) ? DateTime.tryParse(nasc) : null;
    if (dt == null || dt.isAfter(DateTime.now())) {
      e['nasc'] = 'Data de nascimento inválida.';
    }
  }

  final tel = d['tel'] as String;
  if (tel.isNotEmpty && !RegExp(r'^\d{10,11}$').hasMatch(tel.replaceAll(RegExp(r'\D'), ''))) {
    e['tel'] = 'Telefone inválido. Use DDD + número.';
  }

  final em = validaEmail(d['email'] as String);
  if (em.isNotEmpty) e['email'] = em;

  if ((d['cidade'] as String).isEmpty) e['cidade'] = 'Informe sua cidade.';

  final uf = d['uf'] as String;
  if (uf.isEmpty) {
    e['uf'] = 'Escolha um estado.';
  } else if (!ufs.contains(uf)) {
    e['uf'] = 'Estado inválido.';
  }

  final interesse = d['interesse'] as String;
  if (interesse.isEmpty) {
    e['interesse'] = 'Escolha um interesse.';
  } else if (!interesses.contains(interesse)) {
    e['interesse'] = 'Interesse inválido.';
  }
  return (d, e);
}

Resultado validaMensagem(Map<String, dynamic> b) {
  final d = <String, dynamic>{
    'nome': txt(b['nome'], 120),
    'email': txt(b['email'], 120),
    'assunto': txt(b['assunto'], 120),
    'msg': txt(b['msg'], 2000),
  };
  final e = <String, String>{};

  final nome = d['nome'] as String;
  if (nome.isEmpty) {
    e['nome'] = 'Informe seu nome.';
  } else if (nome.length < 3) {
    e['nome'] = 'O nome precisa ter ao menos 3 letras.';
  }

  final em = validaEmail(d['email'] as String);
  if (em.isNotEmpty) e['email'] = em;

  final msg = d['msg'] as String;
  if (msg.isEmpty) {
    e['msg'] = 'Escreva sua mensagem.';
  } else if (msg.length < 10) {
    e['msg'] = 'A mensagem precisa ter ao menos 10 caracteres.';
  }
  return (d, e);
}

/* ---------- limite simples de envios por IP (anti-spam) ---------- */
final Map<String, List<DateTime>> envios = {};

bool passouDoLimite(String ip) {
  final agora = DateTime.now();
  final lista = (envios[ip] ?? [])
      .where((t) => agora.difference(t) < const Duration(minutes: 1))
      .toList();
  if (lista.length >= 10) {
    envios[ip] = lista;
    return true;
  }
  lista.add(agora);
  envios[ip] = lista;
  return false;
}

/* ---------- utilidades de resposta ---------- */
Future<void> json(HttpRequest req, int status, Object corpo) async {
  req.response
    ..statusCode = status
    ..headers.contentType = ContentType('application', 'json', charset: 'utf-8')
    ..write(jsonEncode(corpo));
  await req.response.close();
}

Future<Map<String, dynamic>?> lerCorpo(HttpRequest req) async {
  final bytes = <int>[];
  await for (final parte in req) {
    bytes.addAll(parte);
    if (bytes.length > 20 * 1024) return null; // limite de 20 KB
  }
  try {
    final obj = jsonDecode(utf8.decode(bytes));
    return obj is Map<String, dynamic> ? obj : null;
  } catch (_) {
    return null;
  }
}

bool ehAdmin(HttpRequest req) {
  final dado = utf8.encode(req.headers.value('x-admin-token') ?? '');
  final real = utf8.encode(adminToken);
  if (adminToken.isEmpty || dado.length != real.length) return false;
  var diff = 0;
  for (var i = 0; i < real.length; i++) {
    diff |= dado[i] ^ real[i];
  }
  return diff == 0;
}

/* ---------- rotas da API ---------- */
Future<void> receber(HttpRequest req, String nome, Resultado Function(Map<String, dynamic>) valida) async {
  final ip = req.connectionInfo?.remoteAddress.address ?? 'desconhecido';
  if (passouDoLimite(ip)) {
    return json(req, 429, {'ok': false, 'erro': 'Muitas tentativas. Aguarde um minuto.'});
  }
  final corpo = await lerCorpo(req);
  if (corpo == null) {
    return json(req, 400, {'ok': false, 'erro': 'Requisição inválida.'});
  }
  final (dados, erros) = valida(corpo);
  if (erros.isNotEmpty) return json(req, 400, {'ok': false, 'erros': erros});
  dados['id'] = novoId();
  dados['em'] = DateTime.now().toUtc().toIso8601String();
  try {
    gravar(nome, dados);
  } catch (_) {
    return json(req, 500, {'ok': false, 'erro': 'Erro ao salvar no servidor.'});
  }
  return json(req, 201, {'ok': true, 'id': dados['id']});
}

Future<void> api(HttpRequest req) async {
  final caminho = req.uri.path;
  final metodo = req.method;

  if (caminho == '/api/cadastros' || caminho == '/api/mensagens') {
    final nome = caminho == '/api/cadastros' ? 'cadastros' : 'mensagens';
    if (metodo == 'POST') {
      return receber(req, nome, nome == 'cadastros' ? validaCadastro : validaMensagem);
    }
    if (metodo == 'GET') {
      if (!ehAdmin(req)) return json(req, 401, {'ok': false, 'erro': 'Não autorizado.'});
      return json(req, 200, ler(nome));
    }
    return json(req, 405, {'ok': false, 'erro': 'Método não permitido.'});
  }
  return json(req, 404, {'ok': false, 'erro': 'Rota não encontrada.'});
}

/* ---------- arquivos estáticos (pasta public) ---------- */
const tipos = {
  'html': 'text/html; charset=utf-8',
  'css': 'text/css; charset=utf-8',
  'js': 'application/javascript; charset=utf-8',
  'json': 'application/json; charset=utf-8',
  'svg': 'image/svg+xml',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'ico': 'image/x-icon',
};

Future<void> estatico(HttpRequest req) async {
  if (req.method != 'GET' && req.method != 'HEAD') {
    req.response.statusCode = 405;
    return req.response.close();
  }
  final segmentos = req.uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segmentos.any((s) => s == '..' || s.contains('\\'))) {
    req.response.statusCode = 400;
    return req.response.close();
  }
  final relativo = segmentos.isEmpty ? 'index.html' : segmentos.join(Platform.pathSeparator);
  final arquivo = File('$pastaPublic${Platform.pathSeparator}$relativo');
  if (!arquivo.existsSync()) {
    req.response
      ..statusCode = 404
      ..headers.contentType = ContentType.text
      ..write('Página não encontrada.');
    return req.response.close();
  }
  final ext = relativo.contains('.') ? relativo.split('.').last.toLowerCase() : '';
  req.response.headers.set('Content-Type', tipos[ext] ?? 'application/octet-stream');
  req.response.headers.set('X-Content-Type-Options', 'nosniff');
  await req.response.addStream(arquivo.openRead());
  await req.response.close();
}

/* ---------- servidor ---------- */
Future<void> tratar(HttpRequest req) async {
  try {
    if (req.uri.path.startsWith('/api/')) {
      await api(req);
    } else {
      await estatico(req);
    }
  } catch (_) {
    try {
      await json(req, 500, {'ok': false, 'erro': 'Erro interno do servidor.'});
    } catch (_) {}
  }
}

Future<void> main() async {
  Directory(pastaData).createSync(recursive: true);
  final servidor = await HttpServer.bind(InternetAddress.anyIPv4, porta);
  print('Site no ar em http://localhost:$porta');
  await for (final req in servidor) {
    tratar(req);
  }
}
