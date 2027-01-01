/* Ponte fra novita.js (lo stesso file della TV) e l'app per iPhone: qui non c'è una pagina web, solo il motore JavaScript di iOS.
   Le funzioni che cominciano con __ sono scritte in Swift (RealNews.swift) e, per le prove, in node. */
var window = this;
var document = {
  body: { classList: { contains: function () { return false; } } },
  createElement: function () { var v = ''; return { set innerHTML(s) { v = ponteTesto(String(s)); }, get value() { return v; } }; }
};
function ponteTesto(s) { // &agrave; &#39; &#x2019; …
  return s.replace(/&(#x?[0-9a-f]+|[a-z][a-z0-9]*);/gi, function (all, n) {
    if (n.charAt(0) === '#') { var c = /^#x/i.test(n) ? parseInt(n.slice(2), 16) : parseInt(n.slice(1), 10); return c > 0 && c < 0x110000 ? String.fromCodePoint(c) : all; }
    return PONTE_NOMI[n] || all;
  });
}
var PONTE_NOMI = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0', agrave: 'à', aacute: 'á', acirc: 'â', atilde: 'ã', auml: 'ä', aring: 'å', aelig: 'æ', ccedil: 'ç', egrave: 'è', eacute: 'é', ecirc: 'ê', euml: 'ë',
  igrave: 'ì', iacute: 'í', icirc: 'î', iuml: 'ï', ntilde: 'ñ', ograve: 'ò', oacute: 'ó', ocirc: 'ô', otilde: 'õ', ouml: 'ö', oslash: 'ø', ugrave: 'ù', uacute: 'ú', ucirc: 'û', uuml: 'ü', yacute: 'ý', yuml: 'ÿ', szlig: 'ß',
  Agrave: 'À', Aacute: 'Á', Acirc: 'Â', Atilde: 'Ã', Auml: 'Ä', Aring: 'Å', AElig: 'Æ', Ccedil: 'Ç', Egrave: 'È', Eacute: 'É', Ecirc: 'Ê', Euml: 'Ë', Igrave: 'Ì', Iacute: 'Í', Icirc: 'Î', Iuml: 'Ï', Ntilde: 'Ñ', Ograve: 'Ò', Oacute: 'Ó',
  Ocirc: 'Ô', Otilde: 'Õ', Ouml: 'Ö', Oslash: 'Ø', Ugrave: 'Ù', Uacute: 'Ú', Ucirc: 'Û', Uuml: 'Ü', Yacute: 'Ý', rsquo: '’', lsquo: '‘', ldquo: '“', rdquo: '”', laquo: '«', raquo: '»', hellip: '…', ndash: '–', mdash: '—', bull: '•', middot: '·', deg: '°', euro: '€', copy: '©', reg: '®', trade: '™', shy: '\u00ad', times: '×', iexcl: '¡', iquest: '¿' };
var ponteT = { n: 0, f: {} };
function setTimeout(f, ms) { var i = ++ponteT.n; ponteT.f[i] = f; __timer(i, ms || 0); return i; }
function clearTimeout(i) { delete ponteT.f[i]; }
function ponteTimer(i) { var f = ponteT.f[i]; delete ponteT.f[i]; if (f) f(); }
var ponteR = { n: 0, f: {} };
function ponteRisposta(i, st, body) { var f = ponteR.f[i]; delete ponteR.f[i]; if (f) f(st, body); }
function ponteChiedi(url, name, value, gz, done) { var i = ++ponteR.n; ponteR.f[i] = done; __http(i, url, name || '', value || '', gz ? 1 : 0); }
function XMLHttpRequest() {}
XMLHttpRequest.prototype = {
  open: function (m, u) { this.u = u; }, setRequestHeader: function (n, v) { this.n = n; this.v = v; },
  send: function () { var x = this; ponteChiedi(x.u, x.n, x.v, false, function (st, body) { if (!st) return x.onerror(); x.status = st; x.responseText = body; x.onload(); }); }
};

var ponteMem = {}, N = null;
function avvia() { // si chiama dopo servizi.js e novita.js
  N = Novita({
    $: function () { return null; }, $$: function () { return []; }, esc: function (s) { return String(s == null ? '' : s); }, toast: function () {}, cssUrl: function (u) { return u; }, plainName: function (s) { return s; }, place: 'questo iPhone',
    S: {
      get: function (k, d) { if (!(k in ponteMem)) { var t = __leggi(k); ponteMem[k] = t == null ? undefined : JSON.parse(t); } return ponteMem[k] === undefined || ponteMem[k] === null ? d : ponteMem[k]; },
      set: function (k, v) { ponteMem[k] = v; __scrivi(k, v === null || v === undefined ? '' : JSON.stringify(v)); }
    },
    gzText: function (u) { return new Promise(function (ok, no) { ponteChiedi(u, '', '', true, function (st, t) { if (st === 200 && t) ok(t); else no(new Error(st ? 'errore ' + st : 'non risponde')); }); }); },
    screens: function () { return [{ scr: { news: __cambiato } }]; }
  });
}
// Due film con lo stesso nome non sono lo stesso film: il codice di TMDB (quando la fonte lo dà) li distingue.
function ponteChiave(x) { return x.id && x.at ? 'e' + x.id : N.key(x) + '|' + (x.k || '') + (x.tm ? '#' + x.tm : ''); }
var ponteX = {}; // titoli dell'ultima pagina letta: piattaforma -> chiave -> titolo
function carta(s, z, x) {
  if (x.at) return { id: 'e' + x.id, t: x.t, ev: { at: x.at, stato: N.evState(x), dice: N.evSay(x), c: x.c, g: String(x.g || ''), h: x.h, a: x.a, im: x.im, r: x.r, v: x.v } };
  var i = N.info(x), su = N.test.dIt(Date.now());
  return { id: ponteChiave(x), t: x.t, k: x.k || '', n: z.top ? x.n || 0 : 0, sub: z.sub(x) || '', s: x.s || '', tall: i.tall, back: i.back, plot: i.plot, genre: i.genre, y: i.date, len: i.len, names: i.names, dice: N.kind(s, x), futuro: !!(x.d && x.d > su), pronto: N.ready(x) };
}
function pagina(id) {
  var s = N.of(id); if (!s) return 'null'; var m = ponteX[id] = {};
  var rows = N.sections(s).map(function (z) { return { id: z.id, title: z.title, src: z.src || '', why: z.why || '', top: !!z.top, items: z.items.map(function (x) {
    var c = carta(s, z, x), o = m[c.id]; if (o && (o.y || '') !== (x.y || '') && o.y && x.y) c.id += '#' + x.y; // omonimi senza codice: l'anno
    m[c.id] = x; return c;
  }).filter(function (c, i, l) { for (var j = 0; j < i; j++) if (l[j].id === c.id) return false; return true; }) }; });
  return JSON.stringify({ nome: s.nome, web: s.web || '', nota: s.nota || '', canali: s.titoloCanali || '', sport: !!s.fonti.eventi, occupata: N.busy(s), senzaChiavi: N.noKeys(s), righe: rows });
}
function carica(id, force) { var s = N.of(id); if (s) N.load(s, force); }
function completa(id, keys) { var m = ponteX[id] || {}; N.fillIn(keys.map(function (k) { return m[k]; }).filter(Boolean), function () { __cambiato(); }); }
/** Scheda completa: done riceve il testo JSON, anche se TMDB non risponde. */
function scheda(id, key, req) {
  var s = N.of(id), x = (ponteX[id] || {})[key]; if (!x) return __scheda(req, 'null');
  function out(err) { __scheda(req, JSON.stringify(N.sheet(s, x, err))); }
  N.read(x).then(function () { out(''); }, function (e) { out(e.message); });
}
function chiave(k, v, req) { if (!v) { N.dropKey(k); return __scheda(req, '"tolta"'); } N.tryKey(k, v).then(function (t) { __scheda(req, JSON.stringify(t)); }); }
function haChiave(k) { return !!N.hasKey(k); }
