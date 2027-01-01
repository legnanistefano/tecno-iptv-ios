/* Novità, prossime uscite, Top 10 e scadenze delle piattaforme. Qui non c'è nessun titolo scritto a mano:
   tutto arriva dalle fonti elencate in servizi.js e ogni sezione dice da dove e quando. Se una fonte manca, lo dice.
   È la versione per la TV di android/app/src/main/assets/phone/fonti.js: stesse fonti, stesse regole. Chromium 56: niente ?. ?? spread di oggetti, padStart, matchAll. */
window.Novita = function (T) {
  'use strict';
  var $ = T.$, $$ = T.$$, esc = T.esc, S = T.S, toast = T.toast, plain0 = T.plainName;
  var SVC = (window.TECNO_SERVIZI || {}).servizi || [];
  SVC = SVC.filter(function (s) { return s.attivo && s.fonti; });
  var DAY = 864e5, MES = ['gennaio', 'febbraio', 'marzo', 'aprile', 'maggio', 'giugno', 'luglio', 'agosto', 'settembre', 'ottobre', 'novembre', 'dicembre'];
  var SCREEN = { hbo: 'hbomax', crunchy: 'crunchyroll', now: 'sky' }; // schermate della TV con un nome diverso da quello in servizi.js
  function pad2(n) { return (n < 10 ? '0' : '') + n; }
  function num(x) { var n = parseFloat(x); return isNaN(n) ? 0 : n; }
  function txt(x) { return x == null ? '' : String(x).trim(); }
  function uniq(l) { return l.filter(function (x, i) { return l.indexOf(x) === i; }); }
  function concat(ls) { return [].concat.apply([], ls); }
  function copy(a, b) { var o = {}; [a, b].forEach(function (x) { Object.keys(x || {}).forEach(function (k) { o[k] = x[k]; }); }); return o; }

  // ---------- giorni: sempre quelli dell'Italia, anche se la TV è su un altro fuso ----------
  function lastSunday(y, m) { var d = new Date(Date.UTC(y, m + 1, 0)); return Date.UTC(y, m, d.getUTCDate() - d.getUTCDay(), 1); } // l'ora cambia all'1 UTC
  function rome(ms) { var y = new Date(ms).getUTCFullYear(); return new Date(ms + (ms >= lastSunday(y, 2) && ms < lastSunday(y, 9) ? 2 : 1) * 36e5); }
  function dIt(ms) { if (isNaN(ms)) throw new Error('pagina cambiata'); return rome(ms).toISOString().slice(0, 10); }
  function dAdd(d, n) { var p = d.split('-').map(Number); return new Date(Date.UTC(p[0], p[1] - 1, p[2] + n)).toISOString().slice(0, 10); }
  function dText(d, y) { var p = d.split('-').map(Number); return (p[2] === 1 ? '1º' : p[2]) + ' ' + MES[p[1] - 1] + (y ? ' ' + p[0] : ''); }
  function art(p, d, t) { var v = /-(08|11)$/.test(d); return (p === 'il' ? (v ? 'l’' : 'il ') : v ? p + 'l’' : p + ' ') + (t == null ? dText(d) : t); } // il 9, l'8, al 9, all'11
  function whenT(ms) { var d = dIt(ms), t = dIt(Date.now()), h = rome(ms); return (d === t ? 'oggi' : d === dAdd(t, -1) ? 'ieri' : art('il', d, dText(d, 1))) + ' alle ' + pad2(h.getUTCHours()) + ':' + pad2(h.getUTCMinutes()); }

  // ---------- scaricare ----------
  // o.bin = dati compressi, o.key = chiave, che va nell'intestazione e solo alla sua fonte
  function srcGet(url, o) {
    o = o || {};
    return new Promise(function (ok, no) {
      var x = new XMLHttpRequest(); x.open('GET', url); x.timeout = 60000; if (o.bin) x.responseType = 'arraybuffer';
      if (o.key && /^https:\/\/api\.movieofthenight\.com\//.test(url)) x.setRequestHeader('X-API-Key', o.key);
      if (o.key && /^https:\/\/api\.themoviedb\.org\//.test(url)) x.setRequestHeader('Authorization', 'Bearer ' + o.key);
      x.onload = function () {
        if (x.status === 200) return ok(o.bin ? x.response : x.responseText);
        var e = new Error(x.status === 401 || x.status === 403 ? 'accesso rifiutato' : x.status === 429 ? 'troppe richieste' : 'errore ' + x.status); e.st = x.status; no(e);
      };
      x.onerror = x.ontimeout = function () { no(new Error('non risponde')); };
      x.send();
    });
  }
  function json(t) { try { return JSON.parse(t); } catch (e) { throw new Error('risposta non valida'); } }
  function unEsc(s) { var t = document.createElement('textarea'); t.innerHTML = s; return t.value; }
  function need(l) { if (!l.length) throw new Error('pagina cambiata'); return l; }
  function nextData(h) { var m = h.match(/id="__NEXT_DATA__"[^>]*>([\s\S]*?)<\/script>/); if (!m) throw new Error('pagina cambiata'); return json(m[1]); }
  function unJs(s) { // testo dentro uno script: \" \' \x20 \u00e9, anche scritti due volte
    for (var i = 0; i < 2; i++) s = s.replace(/\\(?:u([0-9a-f]{4})|x([0-9a-f]{2})|(["'\\\/]))/gi, function (_, u, x, c) { return c || String.fromCharCode(parseInt(u || x, 16)); });
    return s;
  }
  function season(t) { // «Emily in Paris: Season 6» -> [titolo, edizione]
    var z = t.match(/: (?:Season (\d+)|(Limited Series)|(Part|Volume) (\d+))$/);
    return !z ? [t, ''] : [t.slice(0, z.index), z[1] ? 'Stagione ' + z[1] : z[2] ? 'Miniserie' : (z[3] === 'Part' ? 'Parte ' : 'Volume ') + z[4]];
  }

  /** Titoli già letti che restano in elenco. Se la data è dopo l'ultima lettura la fonte li aveva solo annunciati: u = 1. */
  function keep(old, ok) { var at = old.at ? dIt(old.at) : ''; return (old.l || []).filter(ok).map(function (x) { return x.d > at ? copy(x, { u: 1 }) : x; }); }

  // ---------- lettori delle fonti ----------
  /* Un titolo: t nome, d giorno di arrivo in Italia, k film|serie, s stagione, img, w 1 se l'immagine è larga, plot trama italiana, y anno, g generi, dur minuti, cast, url pagina, tm codice TMDB. */
  // La classifica di Netflix arriva in due forme, secondo il browser: già disegnata, o solo come dati dentro la pagina.
  function topData(h, k) {
    var l = [], end = '';
    h.split('"__typename":"PulseTop10ItemEntity","id":"').slice(1).forEach(function (c) {
      function g(r) { var m = c.match(r); return m ? m[1] : ''; }
      var n = +g(/"weeklyRank":(\d+)/), it = +g(/"countryId":"IT","rank":(\d+)/), d = g(/"weekEndDate":"([\d-]{10})"/), i = c.indexOf('"top10Video"'), t = i < 0 ? null : c.slice(i, i + 1500).match(/"title":"((?:[^"\\]|\\.)*)"/), y = i < 0 ? null : c.slice(i, i + 3000).match(/"releaseYear":(\d{4})/), id = g(/"videoId":(\d{6,})/);
      if (!n || n !== it || !t || !d || (end && d !== end) || l.some(function (x) { return x.n === n; })) return; // vale solo la posizione dell'Italia
      end = d; var a = c.indexOf('"sdpArt"'), im = a < 0 ? null : c.slice(a, a + 900).match(/"url":"(https:[^"]+)"/), z = k === 'serie' ? season(unJs(t[1])) : [unJs(t[1]), ''];
      l.push({ n: n, t: z[0], s: z[1], k: k, y: k === 'film' && y ? y[1] : '', img: im ? unJs(im[1]) : '', w: 1, url: id ? 'https://www.netflix.com/it/title/' + id : '' });
    });
    return l.length ? { l: l, a: dAdd(end, -6), b: end } : null;
  }
  function topCards(h, k) {
    var w = h.match(/top10-filters-week-select-selected">\s*([\d/]+)\s*-\s*([\d/]+)/), l = [];
    h.split('data-uia="top10-card"').slice(1).forEach(function (c) {
      var n = c.match(/#top10-num-0*(\d+)/), a = c.match(/data-uia="top10-card-logo"[\s\S]*?alt="([^"]*)"/), id = c.match(/data-id="[^"]*?-(\d{6,})"/), i = c.match(/background-image:url\(([^)]+)\)/); if (!n || !a || !a[1]) return;
      var z = k === 'serie' ? season(unEsc(a[1])) : [unEsc(a[1]), ''];
      l.push({ n: +n[1], t: z[0], s: z[1], k: k, img: i ? unEsc(i[1]) : '', w: 1, url: id ? 'https://www.netflix.com/it/title/' + id[1] : '' });
    });
    if (!w) return null;
    function d(s) { var p = s.split('/').map(Number); return '20' + pad2(p[2]) + '-' + pad2(p[0]) + '-' + pad2(p[1]); }
    return { l: l, a: d(w[1]), b: d(w[2]) };
  }
  var SRC = {
    netflix: { n: 'Netflix, sito stampa italiano', url: 'https://about.netflix.com/it/new-to-watch', ttl: 6, note: 'Netflix pubblica solo i prossimi giorni: l’elenco si allunga da solo ogni volta che l’app lo rilegge.',
      get: async function (old) {
        // Nell’elenco ci sono anche i giochi: hanno un indirizzo /game/ e un loro genere (la scheda "Giochi" del sito).
        var page = await srcGet(this.url), all = nextData(page).props.pageProps.data.data, play = { 82627204: 1 }, game = {};
        (page.match(/netflix\.com\/game\/\d+/g) || []).forEach(function (u) { game[u.split('/').pop()] = 1; });
        all.forEach(function (x) { if (game[x.videoID] && x.genre) play[x.genre] = 1; }); all.forEach(function (x) { if (play[x.genre]) game[x.videoID] = 1; });
        var l = all.filter(function (x) { return x.country === 'IT' && x.startTime && x.title1 && !game[x.videoID]; }).map(function (x) {
          var s = txt(x.title2), same = !s || plain(s) === plain(x.title1) || /^\d{4}$/.test(s), serie = !same && /stagion|miniserie|volume|parte|episod|serie/i.test(s);
          return { t: txt(x.title1), d: dIt(typeof x.startTime === 'number' ? x.startTime : Date.parse(x.startTime)), k: serie ? 'serie' : '', s: same ? '' : s, img: txt(x.image), url: x.videoID ? 'https://www.netflix.com/it/title/' + x.videoID : '' };
        });
        need(l); var from = l.reduce(function (a, x) { return x.d < a ? x.d : a; }, '9999'), had = {}; l.forEach(function (x) { had[nwKey(x)] = 1; }); // un titolo rinviato vale solo con la data nuova
        return { l: l.concat(keep(old, function (x) { return x.d < from && !had[nwKey(x)] && !game[(x.url || '').split('/').pop()]; })) };
      } },
    netflixTop: { n: 'Netflix, Top 10 ufficiale', url: 'https://www.netflix.com/tudum/top10/italy', ttl: 24, note: 'È settimanale. I titoli sono in inglese, come li pubblica Netflix.',
      get: async function () {
        async function one(u, k) {
          var h = await srcGet(u), r = topData(h, k); if (!r || r.l.length < 10) r = topCards(h, k) || r; if (!r) throw new Error('pagina cambiata');
          r.l = need(r.l).sort(function (a, b) { return a.n - b.n; }).slice(0, 10); return r;
        }
        var f = await one(this.url, 'film'), s = await one(this.url + '/tv', 'serie'); // una per volta: sono pagine pesanti per la TV
        if (f.a !== s.a) throw new Error('film e serie di settimane diverse');
        return { film: f.l, serie: s.l, per: 'Settimana ' + art('dal', f.a, f.a.slice(0, 7) === f.b.slice(0, 7) ? (f.a.slice(8) === '01' ? '1º' : +f.a.slice(8)) : dText(f.a, f.a.slice(0, 4) !== f.b.slice(0, 4))) + ' ' + art('al', f.b, dText(f.b, 1)) };
      } },
    crunchyroll: { n: 'Crunchyroll News, feed ufficiale italiano', url: 'https://cr-news-api-service.prd.crunchyrollsvc.com/v1/it-IT/rss', ttl: 6, note: 'Date del calendario stagionale, con i sottotitoli in italiano.',
      get: async function (old) {
        var out = [], it = (await srcGet(this.url)).split('<item>').slice(1), had = {}, seen = {}; need(it);
        it.forEach(function (x) {
          var c = x.match(/<content:encoded>(?:<!\[CDATA\[)?([\s\S]*?)(?:\]\]>)?<\/content:encoded>/), d = x.match(/<pubDate>([^<]+)/), u = x.match(/<link>([^<]+)/);
          if (c && d && u && /seasonal-lineup/.test(u[1])) crSeason(unEsc(c[1]), Date.parse(d[1])).forEach(function (z) { z.c = u[1]; seen[z.c] = 1; out.push(z); });
        });
        out.forEach(function (x) { had[plain(x.t)] = 1; });
        return { l: out.concat(keep(old, function (x) { return !had[plain(x.t)] && !seen[x.c]; })) }; // il calendario esce dal feed dopo qualche settimana: quello già letto resta; un titolo tolto da un calendario ancora presente no
      } },
    rakuten: { n: 'Rakuten TV, elenco ufficiale del catalogo italiano', url: 'https://www.rakuten.tv/it/sitemap.xml.gz', ttl: 24, note: 'Rakuten non dice se un film è gratis, a noleggio o in vendita. Qualche titolo può essere un ritorno.',
      get: async function () {
        async function bytes(u) { var b = await srcGet(u, { bin: 1 }), h = new Uint8Array(b); return h[0] === 31 && h[1] === 139 ? window.gunzip(b) : h; }
        var from = dAdd(dIt(Date.now()), -31), l = [], maps = (T.gzText ? await T.gzText(this.url) : new TextDecoder().decode(await bytes(this.url))).match(/<loc>https:\/\/[^<]+\/it\/sitemap\d+\.xml(?:\.gz)?<\/loc>/g) || [], i, p;
        function film(x) {
          function q(n) { var m = x.match(new RegExp('<video:' + n + '>([\\s\\S]*?)</video:' + n + '>')); return m ? unEsc(m[1]).trim() : ''; }
          var at = x.indexOf('<video:publication_date>'); if (at < 0 || x.substr(at + 24, 10) < from) return;
          var loc = (x.match(/<loc>([^<]+)/) || [])[1] || ''; if (!/\/it\/movies\//.test(loc) || !q('title')) return;
          l.push({ t: q('title'), d: dIt(Date.parse(q('publication_date'))), k: 'film', img: q('thumbnail_loc'), w: 1, plot: q('description'), g: (x.match(/<video:tag>[^<]+/g) || []).slice(0, 3).map(function (m) { return unEsc(m.slice(11)); }), dur: Math.round(num(q('duration')) / 60), url: unEsc(loc) });
        }
        need(maps);
        if (T.gzText) { for (i = 0; i < maps.length; i++) (await T.gzText(maps[i].slice(5, -6))).split('</url>').forEach(film); return { l: need(l) }; } // iPhone: il file lo apre il sistema
        for (i = 0; i < maps.length; i++) { // sono 20 MB di testo: un pezzo alla volta, così il telecomando risponde sempre
          var b = await bytes(maps[i].slice(5, -6)), dec = new TextDecoder(), rest = '';
          for (p = 0; p < b.length; p += 262144) {
            var part = (rest + dec.decode(b.subarray(p, p + 262144), { stream: true })).split('</url>'); rest = part.pop(); part.forEach(film);
            await new Promise(function (r) { setTimeout(r, 4); });
          }
        }
        return { l: need(l) };
      } },
    partite: { n: 'TheSportsDB', url: 'https://www.thesportsdb.com/', ttl: 1, note: '',
      get: async function (old, part) { // campionati in servizi.js: di ognuno la giornata in corso, le due dopo e quella prima
        var L = gare().campionati, by = {}, lg = {}, last = 0, t0 = Date.now() - 36e5 * 30, t1 = Date.now() + 9 * DAY;
        L.forEach(function (c) { by[c.nome] = (old.ev || []).filter(function (x) { return x.c === c.nome && x.at > t0; }); lg[c.nome] = (old.lg || {})[c.nome] || {}; }); // finché un campionato non risponde restano i dati di prima, con la loro data
        function all() { return { ev: [].concat.apply([], L.map(function (c) { return by[c.nome]; })).sort(function (a, b) { return a.at - b.at; }), lg: lg }; }
        async function ask(u) { // la fonte accetta 30 richieste al minuto
          for (var n = 0; ; n++) {
            await wait(Math.max(0, last + 2100 - Date.now())); last = Date.now();
            try { return json(await srcGet('https://www.thesportsdb.com/api/v1/json/' + gare().chiave + '/' + u)).events || []; } catch (e) { if (e.st !== 429 || n > 1) throw e; await wait(25000); }
          }
        }
        function at(e) { return Date.parse(e.strTimestamp + (/Z$|[+]\d\d:/.test(e.strTimestamp) ? '' : 'Z')); }
        function card(c, e) {
          return { id: e.idEvent, t: e.strEvent.split(' vs ').map(function (z) { return (gare().nomi || {})[z] || z; }).join(' - '), at: at(e), c: c.nome, sp: c.sport, g: e.intRound, h: e.strHomeTeamBadge || '', a: e.strAwayTeamBadge || '', im: e.strThumb || '', st: e.strStatus || '', pp: e.strPostponed === 'yes' ? 1 : 0,
            r: e.intHomeScore != null && e.intAwayScore != null ? e.intHomeScore + ' - ' + e.intAwayScore : '', v: e.strVenue || '' };
        }
        for (var i = 0; i < L.length; i++) {
          var c = L[i], got = {}, seen = {}, before = by[c.nome], was = lg[c.nome];
          try {
            var nx = (await ask('eventsnextleague.php?id=' + c.id))[0], r = nx ? +nx.intRound : 0, l, n, to, gap, late = was.late || 0;
            if (!r) { by[c.nome] = before.filter(function (x) { return x.at < Date.now(); }); lg[c.nome] = { at: Date.now() }; part(all()); continue; } // campionato fermo
            var round = async function (k) {
              if (k < 1 || seen[k]) return []; seen[k] = 1;
              var q = (await ask('eventsround.php?id=' + c.id + '&r=' + k + '&s=' + nx.strSeason)).filter(function (e) { return !isNaN(at(e)); }); if (!q.length) { delete seen[k]; return q; }
              q.forEach(function (e) { if (at(e) >= t0 && at(e) <= t1) got[e.idEvent] = card(c, e); });
              by[c.nome] = before.filter(function (x) { return !seen[x.g] && !got[x.id]; }).concat(Object.keys(got).map(function (x) { return got[x]; })); part(all()); return q;
            };
            for (n = 0; n < 6; n++) { // la prossima partita può essere un recupero o un anticipo: ci si sposta fino alla giornata di questi giorni
              l = await round(r); if (!l.length) break;
              gap = (Date.now() - l.map(at).sort(function (a, b) { return a - b; })[l.length >> 1]) / DAY;
              to = gap >= 5 ? r + Math.max(1, Math.round(gap / 7)) : gap < -10 ? Math.max(1, r - Math.round(-gap / 7)) : r; if (seen[to]) break; r = to;
            }
            await round(r + 1); await round(r + 2); await round(r - 1);
            if (!(Date.now() - late < 20 * 36e5)) { for (n = 2; n < 6; n++) await round(r - n); late = Date.now(); } // i recuperi stanno nelle giornate vecchie: basta una volta al giorno
            lg[c.nome] = { at: Date.now(), late: late, next: nx.strEvent && at(nx) > Date.now() ? card(c, nx) : null };
          } catch (e) { lg[c.nome] = { at: was.at, late: was.late, next: was.next, err: e.message }; }
        }
        var ko = L.map(function (c) { return lg[c.nome].err; }); if (ko.every(Boolean)) throw new Error(ko[0]);
        return all();
      } }
  };
  function gare() { return (window.TECNO_SERVIZI || {}).partite || { campionati: [] }; }
  function wait(n) { return new Promise(function (r) { setTimeout(r, n); }); }
  function plain(s) { s = String(s == null ? '' : s).toLowerCase(); return s.normalize ? s.normalize('NFD').replace(/[\u0300-\u036f]/g, '') : s; }
  /** Calendario stagionale di Crunchyroll: «TITOLO Studio: … Sottotitoli: 9 gennaio trama TRAILER TITOLO Studio: …», tutto di seguito. */
  function crSeason(c, pub) {
    var a = c.toLowerCase().lastIndexOf('nuovi simulcast'), out = []; if (a < 0) return out; // prima c'è un indice con le stesse parole
    c = c.slice(a).replace(/^Nuovi simulcast dell[’']\s?\S+ \d{4}/i, '').replace(/\s+/g, ' ').replace(/(\d)\.(?=\d{3})/g, '$1\u2024'); // 5.000: quel punto non chiude la frase
    var IT = /(^|\s)(il|lo|la|i|gli|le|un|una|uno|di|del|della|dei|che|per|con|nel|nella|suo|sua|suoi|è|e|a|al|alla|ma|si|non|dopo|in cui)\s/i, cut = c.split(/\sStudio ?: ?/), name = cut[0].trim();
    for (var i = 1; i < cut.length; i++) {
      var p = cut[i], next = '', re = /(?:GUARDA ORA|TRAILER)\s*\|?\s*/g, m = null, z;
      while ((z = re.exec(p))) m = z;
      if (m) { next = p.slice(m.index + m[0].length).trim(); p = p.slice(0, m.index); }
      else { // senza un segno di separazione il titolo è quello che segue l'ultima frase italiana
        var s = p.match(/[^.!?…]+(?:[.!?…]+|$)/g) || ['']; next = s.pop().trim();
        while (s.length > 1 && !IT.test(' ' + s[s.length - 1].trim() + ' ') && s[s.length - 1].trim().length < 60) next = s.pop().trim() + ' ' + next;
        p = s.join('');
      }
      var q = p.match(/Sottotitoli ?: *(?:Episod[io] [\d-]+: *)?(?:(\d{1,2})|primo) (\w+)(?: \d{4})?\b/i), mo = q ? MES.indexOf(q[2].toLowerCase()) : -1, t = name; name = next;
      if (mo < 0 || !t || /^da annunciare$/i.test(t) || t.length > 140) continue;
      var day = dIt(pub), y0 = +day.slice(0, 4), d = [y0, y0 + 1].map(function (y) { return y + '-' + pad2(mo + 1) + '-' + pad2(+(q[1] || 1)); }).filter(function (x) { return x >= dAdd(day, -31); })[0]; if (!d) continue;
      var plot = p.slice(q.index + q[0].length).replace(/^.*?Episodio \d+ e successivi: \d+ \w+ /, '').replace(/^ *Doppiaggio ?: *(da annunciare|\S+ alle [\d:]+|\d+ \w+) */i, '').trim(), se = t.match(/\s(stagione \d+.*|cour \d+|\d+(?:st|nd|rd|th) season)$/i), nm = se ? t.slice(0, se.index) : t;
      out.push({ t: nm, s: se ? se[1] : '', d: d, k: 'serie', plot: plot.replace(/\u2024/g, '.'), url: 'https://www.crunchyroll.com/it/search?q=' + encodeURIComponent(nm) });
    }
    return out;
  }

  // ---------- fonte con licenza: Streaming Availability (Movie of the Night) ----------
  var SA = 'https://api.movieofthenight.com/v4', SA_GEN = { action: 'Azione', adventure: 'Avventura', animation: 'Animazione', comedy: 'Commedia', crime: 'Crime', documentary: 'Documentario', drama: 'Dramma', family: 'Famiglia', fantasy: 'Fantasy', history: 'Storia', horror: 'Horror', music: 'Musica', mystery: 'Mistero', news: 'Notizie', reality: 'Reality', romance: 'Romantico', scifi: 'Fantascienza', talk: 'Talk show', thriller: 'Thriller', war: 'Guerra', western: 'Western' };
  var MAX = 390; // il piano gratuito dà 1000 richieste al mese, e la stessa chiave serve a TV, telefono e prove sul computer
  function keyOf(k) { return S.get('key.' + k, ''); }
  function saUse() { var m = dIt(Date.now()).slice(0, 7), u = S.get('saUse', {}); if (!u || u.m !== m) u = { m: m, n: 0 }; if (u.g !== dIt(Date.now())) { u.g = dIt(Date.now()); u.k = 0; } return u; }
  /** Le richieste gratuite devono bastare per tutto il mese: ogni giorno si può usare ciò che resta, diviso i giorni che mancano. */
  function saRoom() { var u = saUse(), d = u.g.split('-').map(Number), left = new Date(Date.UTC(d[0], d[1], 0)).getUTCDate() - d[2] + 1; return u.k < (MAX - u.n + u.k) / left; }
  async function saGet(path, key) {
    var u = saUse(); if (u.n >= MAX) throw new Error('richieste gratuite del mese finite per ' + (T.place || 'questa TV')); u.n++; u.k++; S.set('saUse', u);
    return json(await srcGet(SA + path, { key: key || keyOf('sa') }));
  }
  /** Dove si guarda un titolo in Italia su questo catalogo («prime.subscription» = Prime Video, solo con l'abbonamento). */
  function saHere(x, id) { var z = id.split('.'); return (((x || {}).streamingOptions || {}).it || []).filter(function (o) { return (o.service || {}).id === z[0] && (!z[1] || o.type === z[1]); }); }
  function saSince(l, at) { return l.reduce(function (m, o) { return o.availableSince && o.availableSince < m ? o.availableSince : m; }, at); }
  function saItem(x, c) {
    c = c || {}; var im = (x.imageSet || {}).verticalPoster || {}, serie = x.showType === 'series';
    return { t: txt(x.title), ot: txt(x.originalTitle), d: c.timestamp ? dIt(c.timestamp * 1000) : '', k: serie ? 'serie' : 'film', s: c.season ? 'Stagione ' + c.season + (c.episode ? ', episodio ' + c.episode : '') : '', img: im.w360 || im.w240 || '', y: x.releaseYear || x.firstAirYear || '', g: (x.genres || []).map(function (g) { return SA_GEN[g.id] || ''; }).filter(Boolean).slice(0, 3),
      dur: serie ? 0 : num(x.runtime), ns: serie ? num(x.seasonCount) : 0, cast: (x.cast || []).slice(0, 5).join(', '), url: c.link || '', tm: txt(x.tmdbId) };
  }
  function saSrc(s) {
    return { n: 'Streaming Availability di Movie of the Night, con licenza', nota: { nov: 'il giorno è quello in cui la fonte ha visto il titolo' }, url: 'https://www.movieofthenight.com/about/api', ttl: 24, note: '',
      get: async function (old) {
        var o = s.fonti.sa, r = {};
        if (old.v !== 3) old = {}; r.v = 3; var when = copy({}, old.t), now = Date.now();
        function due(k, days) { if (when[k] && now - when[k] < days * DAY - 4 * 36e5) return false; when[k] = now; return true; } // le novità ogni giorno, le classifiche ogni due, uscite e scadenze ogni tre
        r.t = when; // gli elenchi letti prima della 1.9.0 contenevano titoli già presenti da mesi: si rileggono
        async function q(type, item, max, until) { // 25 voci per richiesta; max = quante richieste al massimo; until = ci si ferma ai cambiamenti più vecchi
          var l = [], cur = '', n = 0, low = Infinity;
          do {
            var d = await saGet('/changes?country=it&catalogs=' + o.id + '&change_type=' + type + '&item_type=' + item + '&order_direction=' + (type === 'new' ? 'desc' : 'asc') + '&output_language=en' + (cur ? '&cursor=' + encodeURIComponent(cur) : ''));
            d.changes.forEach(function (c) {
              var x = d.shows[c.showId], at = c.timestamp, se = item === 'season' && ((x || {}).seasons || [])[c.season - 1], z; if (!at || !x) return; low = Math.min(low, at);
              if (type === 'new') { // la fonte segnala come nuovi anche titoli che c'erano già, o che nel frattempo sono spariti: vale «disponibile dal»
                z = saHere(x, o.id); if (!z.length) return;
                if (item === 'show') at = saSince(z, at); else {
                  if (se) at = saSince(saHere(se, o.id), at);
                  var ye = num((se || {}).lastAirYear || (se || {}).firstAirYear || x.lastAirYear); if (ye && ye < num(dIt(Date.now()).slice(0, 4)) - 1) return; // stagioni di anni fa di una serie che c'era già: non sono novità
                }
              }
              l.push(copy(saItem(x, copy(c, { timestamp: at })), { id: c.showId, c: c.timestamp, sa: type === 'new' ? 1 : 0 }));
            });
            cur = (d.hasMore && d.nextCursor) || ''; if (until && low < until) cur = '';
          } while (cur && ++n < (max || 1));
          if (cur) (r.part = r.part || {})[type] = dIt(low * 1000);
          return l;
        }
        async function both(type, max, until) { // se arriva tutta la serie non serve anche la stagione; di più stagioni vale l'ultima
          var a = await q(type, 'show', max, until), had = {}, b = {}; a.forEach(function (x) { had[x.id] = 1; });
          (await q(type, 'season', max, until)).forEach(function (x) { var z = b[x.id]; if (!had[x.id] && (!z || num(x.s.slice(9)) > num(z.s.slice(9)))) b[x.id] = x; });
          return a.concat(Object.keys(b).map(function (k) { return b[k]; }));
        }
        async function topOf(k) { return (await saGet('/shows/top?country=it&service=' + o.id.split('.')[0] + '&show_type=' + k + '&output_language=en')).slice(0, 10).map(function (x, i) { return copy(saItem(x), { n: i + 1 }); }); }
        if (o.arrivi) {
          var t = dIt(Date.now()), a = await both('new', old.at ? 3 : 4, old.at ? old.at / 1000 - 86400 : Date.now() / 1000 - 31 * 86400), ask = o.uscite && due('up', 3), up = ask ? (await both('upcoming')).map(function (x) { return copy(x, { u: 1 }); }) : [], had = {}, cut = r.part && r.part.new || ''; a.concat(up).forEach(function (x) { had[nwKey(x)] = 1; });
          r.l = a.concat(up, keep(old, function (x) { return (x.d <= t || o.uscite && !ask) && (!(x.u || x.d > dIt(old.at)) || x.d <= cut || o.uscite && !ask) && !had[nwKey(x)]; })); // un annuncio resta solo se la fonte lo conferma, o se l'elenco letto non arriva a quel giorno
        }
        if (o.episodi) { // un titolo una volta sola; una serie appena arrivata per intero sta già tra le novità
          var wk = dAdd(dIt(Date.now()), -7), eh = {}, neu = {}; (a || []).forEach(function (x) { if (!x.s) neu[x.id] = x.c; });
          (await q('new', 'episode', 3, Date.now() / 1000 - 7 * 86400)).forEach(function (x) {
            var z = eh[x.id], e = x.s.match(/\d+/g) || []; if (x.d < wk || Math.abs(x.c - neu[x.id]) < 86400) return;
            if (!z) eh[x.id] = z = { x: x, st: e[0], n: 0, hi: 0 }; if (z.st !== e[0]) return;
            z.n++; z.hi = Math.max(z.hi, num(e[1]));
          });
          r.eps = Object.keys(eh).map(function (k) { var z = eh[k]; return copy(z.x, { s: 'Stagione ' + z.st + (z.n > 1 ? ', ' + z.n + ' episodi nuovi' : z.hi ? ', episodio ' + z.hi : '') }); });
        }
        r.exp = due('exp', 3) ? (await q('expiring', 'show')).map(function (x) { return copy(x, { e: 1 }); }) : old.exp || [];
        if (o.top && !due('top', 2)) { r.film = old.film; r.serie = old.serie; r.per = old.per; }
        else if (o.top) { r.film = await topOf('movie'); r.serie = await topOf('series'); r.per = 'Classifica di ' + s.nome + ' in Italia, letta ' + art('il', dIt(Date.now()), dText(dIt(Date.now()), 1)); }
        if (keyOf('tm')) await confirm(s, (r.l || []).concat(r.eps || [], r.film || [], r.serie || []));
        return r;
      } };
  }
  /** Nome italiano, e seconda opinione sugli arrivi: se per un titolo di catalogo JustWatch conosce altre piattaforme italiane ma non questa, le due fonti si contraddicono e il titolo non si mostra. Si richiede ogni giorno. */
  async function confirm(s, l) {
    var names = (s.fonti.tmdb || []).map(function (n) { return plain(n).trim(); }), day = dIt(Date.now()), rec = num(day.slice(0, 4)) - 1, bad = 0;
    await lanes(l.filter(function (x) { return /^(movie|tv)\/\d+$/.test(x.tm || '') && x.ck !== day && (x.ck == null || x.no); }), async function (x) {
      if (bad > 5) return; // TMDB non risponde: si riprova domani
      try {
        var d = await tmGet('/' + x.tm, { append_to_response: 'watch/providers' }), o = ((d['watch/providers'] || {}).results || {}).IT || {}, t = d.title || d.name || '', w = [].concat(o.flatrate || [], o.free || [], o.ads || []).map(function (z) { return plain(z.provider_name).trim(); });
        if (t && !(t === (d.original_title || d.original_name) && !/^(it|en)$/.test(d.original_language || ''))) x.it = t;
        x.ck = day; x.no = x.sa && !x.s && names.length && w.length && num(x.y) < rec && !w.some(function (n) { return names.some(function (m) { return n.indexOf(m) === 0; }); }) ? 1 : 0;
      } catch (e) { bad++; }
    });
  }

  // ---------- catalogo italiano: TMDB, con la disponibilità di JustWatch ----------
  var TMI = 'https://image.tmdb.org/t/p/w342';
  async function tmLists() { // generi in italiano e piattaforme presenti in Italia: il codice di ognuna si cerca per nome, non è scritto qui
    var o = S.get('tmLists', null); if (o && Date.now() - o.at < 7 * DAY) return o;
    o = { at: Date.now(), g: {}, p: {} };
    for (var i = 0; i < 2; i++) {
      var k = ['movie', 'tv'][i];
      (await tmGet('/genre/' + k + '/list', {})).genres.forEach(function (g) { o.g[g.id] = g.name; });
      (await tmGet('/watch/providers/' + k, { watch_region: 'IT' })).results.forEach(function (x) { o.p[plain(x.provider_name).trim()] = x.provider_id; });
    }
    S.set('tmLists', o); return o;
  }
  function catSrc(s) {
    return { n: 'TMDB e JustWatch', url: 'https://www.themoviedb.org/', ttl: 20, note: '',
      get: async function (old, part) {
        var F = s.fonti, L = await tmLists(), ids = F.tmdb.map(function (n) { return L.p[plain(n).trim()]; }).filter(Boolean), r = {}; if (!ids.length) throw new Error('TMDB non ha più questa piattaforma in Italia');
        function item(k, x) { return { t: x.title || x.name || '', k: k === 'movie' ? 'film' : 'serie', y: String(x.release_date || x.first_air_date || '').slice(0, 4), g: (x.genre_ids || []).map(function (g) { return L.g[g]; }).filter(Boolean).slice(0, 3), img: x.poster_path ? TMI + x.poster_path : '', bd: x.backdrop_path || '', tm: k + '/' + x.id }; }
        function page(k, n, more) { return tmGet('/discover/' + k, copy({ watch_region: 'IT', with_watch_providers: ids.join('|'), with_watch_monetization_types: s.tipo === 'gratis' ? 'free|ads' : 'flatrate|free|ads', sort_by: 'popularity.desc', include_adult: 'false', page: n }, more)); }
        async function slow(k, n, more) { // il confronto fa molte richieste: si ferma durante la visione e riprova le pagine che non rispondono
          for (var i = 0; ; i++) {
            while (document.body.classList.contains('playing')) await wait(5000);
            try { return await page(k, n, more); } catch (e) { if (i > 1 || /rifiutat/.test(e.message)) throw e; await wait(i ? 10000 : 2500); }
          }
        }
        async function some(k, n, more) { var l = [], i, d; for (i = 1; i <= n; i++) { d = await page(k, i, more); l = l.concat(d.results.map(function (x) { return item(k, x); })); if (i >= d.total_pages) break; } return l; }
        r.cf = await some('movie', 3); r.cs = await some('tv', 3);
        // Raccolte (serie HBO, film Warner…): il codice di una rete vale solo se TMDB conferma il nome, le case si cercano per nome esatto. Senza conferma la fila non c'è.
        async function who(z) {
          var ok = [], i, d;
          if (z.reti) ok = await nets(z.reti);
          for (i = 0; i < (z.case || []).length; i++) { d = await tmGet('/search/company', { query: z.case[i] }); ok = ok.concat((d.results || []).filter(function (x) { return plain(x.name) === plain(z.case[i]); }).map(function (x) { return x.id; })); }
          return ok.length ? (z.reti ? { with_networks: ok.join('|') } : { with_companies: ok.join('|') }) : null;
        }
        r.rac = [];
        for (var i = 0; i < (F.raccolte || []).length; i++) {
          var z = F.raccolte[i], q = await who(z), l = [], m; if (!q) continue;
          for (m = 0; m < z.tipi.length; m++) l = l.concat(await some(z.tipi[m], 2, q));
          r.rac.push({ n: z.nome, l: l });
        }
        if (F.storico && part) part(copy(r, { ids: old.ids, da: old.da, full: old.full, l: old.l }));
        if (F.storico) { // nessuno pubblica le date di arrivo: si tiene l'elenco di ieri e si guarda cosa c'è in più oggi
          var had = old.ids ? {} : null, all = [], miss = false, t = dIt(Date.now()); if (had) old.ids.split(',').forEach(function (x) { had[x] = 1; });
          for (var j = 0; j < 2; j++) {
            var k = ['movie', 'tv'][j], fix = { sort_by: k === 'movie' ? 'title.asc' : 'name.asc' }, first = await slow(k, 1, fix), tot = Math.min(500, first.total_pages), got = first.results, n = 2; // ordine per nome: per popolarità i titoli cambiano pagina mentre si legge, per data quelli senza data si ripetono
            var run = async function () { while (n <= tot) { var d = await slow(k, n++, fix); got = got.concat(d.results); } };
            await Promise.all([run(), run(), run(), run()]); var one = {}; got = got.filter(function (x) { return !one[x.id] && (one[x.id] = true); });
            if (got.length < first.total_results * 0.97 && tot < 500) throw new Error('catalogo letto solo in parte'); if (got.length < first.total_results) miss = true; got.forEach(function (x) { all.push([k, x]); });
          }
          var now = all.map(function (a) { return a[0].charAt(0) + a[1].id; }), neu = had && old.full ? all.filter(function (a, i) { return !had[now[i]]; }) : [];
          if (neu.length > Math.max(40, now.length * 0.15)) neu = []; // troppi insieme: è cambiato l'elenco della fonte, non sono arrivi
          r.ids = uniq2(now.concat(had ? Object.keys(had) : [])).join(','); r.da = old.full && old.da || t; r.full = miss ? old.full : 1; // un elenco incompleto non fa da confronto: domani i titoli saltati sembrerebbero nuovi
          r.l = neu.map(function (a) { return copy(item(a[0], a[1]), { d: t, v: 1 }); }).concat(old.l || []);
        }
        return r;
      } };
  }
  /** Date di uscita su TMDB: i film con il giorno italiano e il nome della piattaforma accanto, e le serie prodotte dalla piattaforma con il prossimo episodio. */
  async function tmFilms() { // un elenco solo per tutte le piattaforme, una volta al giorno
    var o = S.get('tmFilms', null), t = dIt(Date.now()), l = [], out = [], i = 1, d; if (o && Date.now() - o.at < 20 * 36e5) return o.l;
    do { d = await tmGet('/discover/movie', { region: 'IT', with_release_type: 4, 'release_date.gte': dAdd(t, -30), 'release_date.lte': dAdd(t, 60), include_adult: 'false', sort_by: 'popularity.desc', page: i }); l = l.concat(d.results); } while (++i <= Math.min(5, d.total_pages));
    await lanes(l, async function (x) {
      var r = ((await tmGet('/movie/' + x.id + '/release_dates', {})).results || []).filter(function (z) { return z.iso_3166_1 === 'IT'; })[0];
      ((r || {}).release_dates || []).forEach(function (z) { if (z.type === 4 && z.note) out.push({ t: x.title, d: z.release_date.slice(0, 10), nota: z.note, y: String(x.release_date || '').slice(0, 4), img: x.poster_path ? TMI + x.poster_path : '', bd: x.backdrop_path || '', tm: 'movie/' + x.id }); });
    });
    S.set('tmFilms', { at: Date.now(), l: out }); return out;
  }
  async function lanes(l, f) { var i = 0, run = async function () { while (i < l.length) { while (document.body.classList.contains('playing')) await wait(5000); await f(l[i++]); } }; // durante la visione si ferma
    await Promise.all([run(), run(), run(), run()]); }
  async function nets(o) { // il codice di una rete vale solo se TMDB conferma il nome
    var ok = [], i, l, j; for (i in o) for (l = [].concat(o[i]), j = 0; j < l.length; j++) if (plain((await tmGet('/network/' + l[j], {})).name) === plain(i)) ok.push(l[j]);
    return ok;
  }
  function tmuSrc(s) {
    return { n: 'TMDB', nota: { usc: '«prima TV» è la data nel paese d’origine' }, url: 'https://www.themoviedb.org/', ttl: 20, note: '',
      get: async function () {
        var t = dIt(Date.now()), me = plain(s.nome).trim(), L = await tmLists(), out = [], ok = [], l = [], i, d;
        (await tmFilms()).forEach(function (x) { if (plain(x.nota).trim() === me) out.push(copy(x, { k: 'film', s: '', g: [] })); });
        ok = await nets(s.fonti.reti || {});
        if (ok.length) for (i = 1; i < 4; i++) { d = await tmGet('/discover/tv', { with_networks: ok.join('|'), 'air_date.gte': t, 'air_date.lte': dAdd(t, 60), include_adult: 'false', sort_by: 'popularity.desc', page: i }); l = l.concat(d.results); if (i >= d.total_pages) break; }
        l = l.filter(function (x) { return x.poster_path && /[a-z]/i.test(x.name) && (x.overview || /^(it|en)$/.test(x.original_language)); }); // fuori le serie estere che non hanno una scheda in italiano
        await lanes(l, async function (x) {
          var e = (await tmGet('/tv/' + x.id, {})).next_episode_to_air; if (!e || !e.air_date || !e.season_number) return;
          out.push({ t: x.name, d: e.air_date, or: 1, k: 'serie', s: e.episode_number > 1 ? 'Stagione ' + e.season_number + ', episodio ' + e.episode_number : e.season_number > 1 ? 'Stagione ' + e.season_number : '', y: String(x.first_air_date || '').slice(0, 4), g: (x.genre_ids || []).map(function (g) { return L.g[g]; }).filter(Boolean).slice(0, 3), img: TMI + x.poster_path, bd: x.backdrop_path || '', tm: 'tv/' + x.id, pl: x.popularity });
        });
        out.sort(function (a, b) { return (b.pl || 0) - (a.pl || 0); }); return { l: out };
      } };
  }
  function uniq2(l) { var o = {}; return l.filter(function (x) { if (!x || o[x]) return false; return (o[x] = true); }); }

  // ---------- archivio sulla TV ----------
  // Ogni fonte ha la sua voce (ir.n:…), letta solo quando serve: riscrivere tutto a ogni lettura bloccherebbe la TV.
  var NWD = {}, jobs = {}, drawT = null, was = S.get('news', null);
  if (was) { Object.keys(was).forEach(function (k) { S.set('n:' + k, was[k]); }); S.set('news', null); } // archivio della 1.8.0
  function box(id) { return NWD[id] || (NWD[id] = S.get('n:' + id, null) || {}); }
  function srcDef(s, key) { return key === 'sa' ? saSrc(s) : key === 'cat' ? catSrc(s) : key === 'tmu' ? tmuSrc(s) : SRC[key]; }
  function srcId(s, key) { return key === 'sa' || key === 'cat' || key === 'tmu' ? key + ':' + s.id : key; }
  function srcOn(key) { return key === 'sa' ? !!keyOf('sa') : key === 'cat' || key === 'tmu' ? !!keyOf('tm') : true; }
  function dataOf(s, k) { return box(srcId(s, k)); }
  function srcsOf(s) { var f = s.fonti; return uniq(concat([f.arrivi || [], f.classifica || [], f.scadenza || [], f.tmdb ? ['cat'] : [], f.eventi || []])); }
  function svcOf(id) { return SVC.filter(function (s) { return s.id === id; })[0]; }
  /** Rilegge una fonte. Se non risponde restano i dati di prima, con la loro data. */
  function srcLoad(s, key) {
    var id = srcId(s, key), o = box(id), f = srcDef(s, key); if (jobs[id]) return jobs[id];
    return (jobs[id] = Promise.resolve().then(function () { return f.get(o, function (r) { if (NWD[id] === o) { NWD[id] = o = copy(r, { at: Date.now(), tried: Date.now() }); redraw(); } }); }).then(function (r) {
      var min = dAdd(dIt(Date.now()), -31); if (r.l) r.l = r.l.filter(function (x) { return x.d >= min; });
      if (NWD[id] === o) NWD[id] = copy(r, { at: Date.now(), tried: Date.now() }); // se intanto la chiave è stata tolta, i dati non tornano
    }, function (e) { o.err = e instanceof TypeError ? 'pagina cambiata' : e.message; o.tried = Date.now(); }).then(function () { delete jobs[id]; if (NWD[id]) S.set('n:' + id, NWD[id]); redraw(); }));
  }
  function redraw() { clearTimeout(drawT); drawT = setTimeout(function () { T.screens().forEach(function (e) { if (e.scr.news) e.scr.news(e); }); }, 120); }
  /** Aggiorna le fonti di un servizio se sono vecchie, o tutte subito con force. */
  function newsLoad(s, force) {
    srcsOf(s).filter(srcOn).forEach(function (k) {
      var o = dataOf(s, k), f = srcDef(s, k), now = Date.now(); if (!force && (k !== 'sa' || !o.at || o.v === 3) && (!o.err && now - (o.at || 0) < f.ttl * 36e5 || now - (o.tried || 0) < 6e5)) return;
      if (k === 'sa' && !force && o.at && o.v === 3 && !saRoom()) return;
      srcLoad(s, k);
    });
  }

  // ---------- cosa mostrare ----------
  function nwKey(x) { return plain(x.t).replace(/[^a-z0-9]+/g, ' ').trim() + '|' + (String(x.s || '').match(/\d+/) || [''])[0].replace(/^1$/, ''); }
  /** Titoli di una sezione: unisce le fonti, toglie i doppioni, tiene solo i giorni giusti. */
  function newsList(s, what) {
    var t = dIt(Date.now()), had = {}, l = [], exp = what === 'exp', used = {};
    (s.fonti[exp ? 'scadenza' : 'arrivi'] || []).filter(srcOn).forEach(function (k) {
      var at = dataOf(s, k).at ? dIt(dataOf(s, k).at) : '';
      (dataOf(s, k)[exp ? 'exp' : 'l'] || []).forEach(function (x) {
        var ok = what === 'nov' ? !x.or && x.d <= t && x.d >= dAdd(t, -30) : what === 'usc' ? x.d > t && x.d <= dAdd(t, 60) : x.d >= t; if (!ok || x.no) return;
        // lo stesso titolo può arrivare da due fonti con nomi diversi: si riconosce dal codice TMDB, dal numero di Netflix o da uno dei suoi nomi
        var c = x.tm || '', se = nwKey(x).split('|')[1], nf = (String(x.url || '').match(/netflix\.com\/(?:[a-z-]+\/)?title\/(\d+)/) || [])[1], ids = uniq([x.t, x.it, x.ot].filter(Boolean).map(function (n) { return nwKey({ t: n, s: x.s }); }).concat(c ? [c + '|' + se] : [], nf ? ['nf' + nf + '|' + se] : []));
        var z = ids.map(function (q) { return had[q]; }).filter(function (z) { return z && !(c && z.c && c !== z.c); })[0];
        if (z) { if (z.x.sa && k === 'tmu' && !x.or && x.d < z.x.d) z.x = l[z.i] = copy(z.x, { d: x.d, sa: 0 }); } // il giorno italiano di TMDB è più preciso di quello in cui la fonte ha visto il titolo
        else { z = { x: what === 'nov' && x.d > at ? copy(x, { u: 1 }) : x, i: l.length, c: c }; l.push(z.x); used[k] = 1; }
        ids.forEach(function (q) { had[q] = had[q] || z; }); if (c && !z.c) z.c = c;
      });
    });
    l = l.map(function (x, i) { return [x, i]; }).sort(function (a, b) { // a pari giorno resta l'ordine della fonte (i vecchi Chromium lo mescolano)
      var p = a[0].d, q = b[0].d; return p === q ? a[1] - b[1] : (p < q) === (what === 'nov') ? 1 : -1;
    }).map(function (x) { return x[0]; });
    l.from = Object.keys(used); return l;
  }
  function nwPic(x) { return x.img || (tmOf(x) || {}).img || ''; }
  function fitPic(u, w) { return String(u || '').replace(/^(https:\/\/images-\d+\.rakuten\.tv\/.+)\.(jpe?g)$/i, '$1-width' + w + '-quality80.$2'); } // Rakuten dà immagini fino a 4K: alla TV serve la copia piccola
  /** Da dove viene una fila e quando è stata letta: una riga corta accanto al titolo. */
  function srcLine(s, keys, det) {
    return keys.filter(function (k) { return srcOn(k) && dataOf(s, k).at; }).map(function (k) {
      var o = dataOf(s, k), f = srcDef(s, k); return f.n + ((f.nota || {})[det] ? ' (' + f.nota[det] + ')' : '') + (o.err ? ': ora non si legge (' + o.err + '), dati di ' : ', letto ') + whenT((o.t || {})[{ usc: 'up', top: 'top', exp: 'exp' }[det]] || o.at);
    }).join('. ');
  }
  /** Quando non c'è niente: il motivo vero. */
  function whyNot(s, what, keys) {
    var why = (s.fonti.perche || {})[what], off = keys.filter(function (k) { return !srcOn(k); }), on = keys.filter(srcOn);
    if (on.some(function (k) { return jobs[srcId(s, k)]; })) return 'Leggo la fonte…';
    var cat = what === 'novita' && on[0] === 'cat' && !dataOf(s, 'cat').err && dataOf(s, 'cat').da; if (cat) return s.nome + ' non pubblica le date di arrivo. ' + art('Dal', cat) + ' l’app confronta ogni giorno il suo catalogo: qui compaiono i titoli in più. Ultimo confronto: ' + whenT(dataOf(s, 'cat').at) + '.';
    var bad = on.map(function (k) { return dataOf(s, k); }).filter(function (o) { return o.err && !o.at; })[0]; if (bad) return 'La fonte non si legge: ' + esc(bad.err) + '.';
    bad = on.map(function (k) { return dataOf(s, k); }).filter(function (o) { return o.err; })[0]; if (bad) return 'Ora la fonte non si legge (' + esc(bad.err) + '). Ultima lettura: ' + whenT(bad.at) + '.';
    if (off.length) return (why ? esc(why) + ' ' : '') + 'Si può avere con la chiave gratuita.';
    if (on.indexOf('sa') >= 0) return dataOf(s, 'sa').at ? 'La fonte con licenza non aveva questi dati nell’ultima lettura, ' + whenT(dataOf(s, 'sa').at) + '.' : 'Non ancora letto: scegli «Aggiorna».';
    var o = on.length ? dataOf(s, on[0]) : {}; if (on.length && !o.at) return 'Non ancora letto: scegli «Aggiorna».';
    if (on[0] === 'crunchyroll' && !(o.l || []).length) return 'Nell’ultima lettura, ' + whenT(o.at) + ', il feed non conteneva il calendario della stagione.';
    return why ? esc(why) : 'Nell’ultima lettura, ' + whenT(o.at) + ', la fonte non indicava nessun titolo con una data.';
  }
  /** I dati veri di una piattaforma, nell'ordine in cui vanno mostrati: [{ id, title, items, sub, src, why }].
      È il «/api/platform/{id}» dell'app, che legge le fonti da sola e non ha bisogno di un computer acceso. */
  function sections(s) {
    if (s.fonti.eventi) return events(s);
    var F = s.fonti, arr = F.arrivi || [], cl = F.classifica || [], sc = F.scadenza || [], out = [], c = F.tmdb ? dataOf(s, 'cat') : {}, a = srcOn('sa') ? dataOf(s, 'sa') : {};
    function lab(x) { return [x.s, x.or ? 'prima TV ' + art('il', x.d) : x.v ? 'visto ' + art('dal', x.d) : x.u && x.d <= dIt(Date.now()) ? 'annunciato per ' + art('il', x.d) : dText(x.d)].filter(Boolean).join(', ').replace(/^./, function (c) { return c.toUpperCase(); }); }
var nov = newsList(s, 'nov'), usc = newsList(s, 'usc');
    out.push({ id: 'nov', title: 'Aggiunti di recente', items: nov, sub: lab, src: srcLine(s, nov.from, 'nov'), why: whyNot(s, 'novita', arr) });
    var tk = cl.filter(function (k) { var o = dataOf(s, k); return srcOn(k) && (o.film || []).length + (o.serie || []).length; })[0], top = tk && dataOf(s, tk);
    if (top) [['film', 'film'], ['serie', 'serie']].forEach(function (k) {
      if ((top[k[0]] || []).length) out.push({ id: 'top' + k[0], title: 'Top 10 in Italia: ' + k[1], top: true, items: top[k[0]], sub: function (x) { return x.s || ''; }, src: top.per + '. ' + srcLine(s, [tk], 'top') });
    });
    else out.push({ id: 'top', title: 'Top 10 in Italia', items: [], why: 'Classifica non disponibile. ' + whyNot(s, 'classifica', cl) });
    out.push({ id: 'usc', title: 'In uscita', items: usc, sub: lab, src: srcLine(s, usc.from, 'usc'), why: whyNot(s, 'uscite', F.sa && !F.sa.uscite ? arr.filter(function (k) { return k !== 'sa'; }) : arr) });
    if (F.sa && F.sa.episodi && (a.eps || []).length) out.push({ id: 'eps', title: 'Nuovi episodi della settimana', items: a.eps, sub: lab, src: srcLine(s, ['sa']) });
    (srcOn('cat') && c.rac || []).forEach(function (r, i) { if (r.l.length) out.push({ id: 'rac' + i, title: r.n, items: r.l, sub: none, src: srcLine(s, ['cat']) }); });
    if (srcOn('cat')) [['cf', 'Film'], ['cs', 'Serie']].forEach(function (k) { if ((c[k[0]] || []).length) out.push({ id: k[0], title: k[1], items: c[k[0]], sub: none, src: srcLine(s, ['cat']) }); });
    var exp = newsList(s, 'exp'); if (exp.length) out.push({ id: 'exp', title: 'In scadenza', items: exp, sub: function (x) { return 'Fino ' + art('al', x.d); }, src: srcLine(s, sc, 'exp') });
    return out;
  }
  function none() { return ''; }
  /** Stato di una partita. Il risultato si mostra solo se lo dà la fonte; durante la partita non arriva, e si dice «in corso» solo dall'orario. */
  function evState(x) {
    var n = Date.now(), fin = /^(FT|AET|PEN|Match Finished)$/i.test(x.st);
    return x.pp || /postp|canc|susp|abd/i.test(x.st) ? 'off' : fin ? 'fine' : x.at > n ? 'poi' : n - x.at < 115 * 6e4 ? 'ora' : 'fine';
  }
  function hm(ms) { var d = rome(ms); return pad2(d.getUTCHours()) + ':' + pad2(d.getUTCMinutes()); }
  function evDay(ms) { var d = dIt(ms), t = dIt(Date.now()); return d === t ? 'Oggi' : d === dAdd(t, 1) ? 'Domani' : ['domenica', 'lunedì', 'martedì', 'mercoledì', 'giovedì', 'venerdì', 'sabato'][rome(ms).getUTCDay()] + ' ' + dText(d); }
  function evSay(x) { var z = evState(x); return z === 'off' ? 'Rinviata' : z === 'ora' ? 'In corso dalle ' + hm(x.at) : z === 'fine' ? 'Finita' + (x.r ? ': ' + x.r : '') : evDay(x.at) + ' alle ' + hm(x.at); }
  /** Le file di una piattaforma di sport. */
  function events(s) {
    var o = dataOf(s, 'partite'), l = o.ev || [], lg = o.lg || {}, t = dIt(Date.now()), out = [], L = gare().campionati, wait = busy(s) ? 'Leggo il calendario…' : '';
    function pick(f) { return l.filter(f); }
    function err(c) { return o.err || (lg[c.nome] || {}).err || ''; }
    function read(c) { return (lg[c.nome] || {}).at || 0; }
    function names(z) { return esc(z.map(function (c) { return c.nome; }).join(', ').replace(/, ([^,]*)$/, ' e $1')); }
    /** Fonte e ora di lettura; un campionato che non risponde lo dice, con la data dei suoi dati. */
    function line(z) {
      var ok = z.filter(function (c) { return read(c) && !err(c); }), ko = z.filter(err), at = ok.length ? Math.min.apply(null, ok.map(read)) : 0;
      return [at ? 'TheSportsDB, letto ' + whenT(at) : 'TheSportsDB'].concat(ko.map(function (c) { return c.nome + ' ora non si legge (' + err(c) + ')' + (read(c) ? ', dati di ' + whenT(read(c)) : ''); })).join('. ');
    }
    function none1(when) { // si nega solo per i campionati letti davvero
      var ok = L.filter(read), ko = L.filter(function (c) { return !read(c); }); if (wait) return wait;
      return (ok.length ? 'Nessuna partita di ' + names(ok) + ' ' + when + '.' : '') + (ko.length ? ' Manca il calendario di ' + names(ko) + '.' : '');
    }
    var now = pick(function (x) { return evState(x) === 'ora'; }), day = pick(function (x) { return dIt(x.at) === t; }), next = pick(function (x) { var d = dIt(x.at); return d > t && d <= dAdd(t, 7); }), src = line(L);
    var first = l.concat(L.map(function (c) { return (lg[c.nome] || {}).next; }).filter(Boolean)).filter(function (x) { return x.at > Date.now() && evState(x) !== 'off'; }).sort(function (a, b) { return a.at - b.at; })[0], then = first && !wait ? ' La prossima: ' + esc(first.t) + ', ' + evSay(first).replace(/^(Oggi|Domani)/, function (z) { return z.toLowerCase(); }) + '.' : '';
    if (!o.at) return [{ id: 'ev', title: 'Eventi in programma', items: [], why: wait || 'Palinsesto non disponibile. ' + whyNot(s, 'uscite', ['partite']) }];
    if (!l.length) return [{ id: 'ev', title: 'Eventi in programma', items: [], src: src, why: none1('nei prossimi 9 giorni') + then }];
    out.push({ id: 'evora', title: 'In diretta ora', items: now, src: src, why: none1('in corso') + then });
    out.push({ id: 'evoggi', title: 'Oggi', items: day, src: src, why: none1('oggi') });
    out.push({ id: 'evsette', title: 'Prossimi 7 giorni', items: next, src: src, why: none1('nei prossimi 7 giorni') });
    L.forEach(function (c) { var z = pick(function (x) { return x.c === c.nome && x.at > Date.now() - 36e5 * 2; }); if (z.length) out.push({ id: 'ev:' + c.id, title: c.nome, items: z, src: line([c]) }); });
    return out;
  }
  /** Quello che serve a una carta o al riquadro in evidenza: immagini alta e larga, trama, genere, anno, durata. */
  /** Il titolo italiano di TMDB, se la fonte ha dato quello inglese e il codice del titolo è certo. Di un titolo senza nome italiano resta quello della fonte. */
  function nameOf(x) { if (x.it) return x.it; var m = x.tm && tmOf(x); return m && m.t && !(m.t === m.ot && !/^(it|en)$/.test(m.ol || '')) ? m.t : x.t; }
  function info(x) {
    var m = tmOf(x) || {}, ns = x.ns || m.ns, du = x.dur || m.dur;
    return { card: x.w && !x.bd && !m.bd ? fitPic(x.img, 400) : '', tall: (!x.w && x.img) || m.img || '', back: (x.bd ? 'https://image.tmdb.org/t/p/w780' + x.bd : '') || m.bd || (x.w ? fitPic(x.img, 1280) : ''), plot: x.plot || m.plot || '', genre: (x.g && x.g.length ? x.g : m.g || []).join(', '), date: String(x.y || m.y || ''), rating: '', len: du ? mins(du) : ns ? (ns === 1 ? '1 stagione' : ns + ' stagioni') : '', names: uniq([nameOf(x), x.t, m.t, x.ot, m.ot].filter(Boolean)), t: nameOf(x) };
  }
  /** Quando arriva un titolo, per la scheda. Le date «prima TV» sono quelle del paese d'origine: TMDB non dà quelle italiane delle serie. */
  function whenLine(x) {
    var d = dText(x.d, 1), t = dIt(Date.now());
    return x.e ? 'Disponibile fino ' + art('al', x.d, d) : x.or ? 'Prima TV ' + art('il', x.d, d) + ' (data originale: in Italia può essere il giorno dopo)' : x.v ? 'Visto in catalogo per la prima volta ' + art('il', x.d, d) : x.d > t ? 'Arriva ' + art('il', x.d, d) : x.u ? 'Annunciato per ' + art('il', x.d, d) : x.sa ? 'In catalogo ' + art('dal', x.d, d) : 'Arrivato ' + art('il', x.d, d);
  }
  function kindLine(s, x) { // la frase sopra il titolo in evidenza
    return !x.d ? (x.n ? 'Numero ' + x.n + ' in Italia' : '') : x.e ? 'Disponibile fino ' + art('al', x.d) : x.or ? 'Prima TV ' + art('il', x.d) : x.d > dIt(Date.now()) ? 'Arriva ' + art('il', x.d) : x.v ? 'Visto in catalogo per la prima volta ' + art('il', x.d) : x.u ? 'Annunciato per ' + art('il', x.d) : x.sa ? 'In catalogo ' + art('dal', x.d) : 'Arrivato ' + art('il', x.d);
  }
  /** TV LG: apre un'altra app della TV. */
  function lgOpen(id, params, no) {
    try {
      var b = new window.PalmServiceBridge(); b.onservicecallback = function (m) { try { if (JSON.parse(m).returnValue === false) no(); } catch (e) {} };
      b.call('luna://com.webos.applicationManager/launch', JSON.stringify({ id: id, params: params }));
    } catch (e) { no(); }
  }
  /** Apre sulla TV l'app della piattaforma. I codici delle app non sono scritti qui: si cerca il nome tra quelle installate. */
  function openApp(s) {
    var re = new RegExp(s.tv || '^' + plain(s.nome).replace(/[^a-z0-9 ]/g, '\\$&'), 'i');
    function no() { toast('Su questa TV non trovo l’app di ' + s.nome, 4000); }
    if (T.lg) { lgOpen('com.webos.app.browser', { target: s.web }, function () { toast('Non riesco ad aprire ' + s.nome + ' su questa TV', 4000); }); return; } // LG non dice quali app ci sono: si apre il sito nel browser della TV
    try { tizen.application.getAppsInfo(function (l) { var a = l.filter(function (x) { return re.test(plain(x.name)); })[0]; if (!a) return no(); tizen.application.launch(a.id, function () {}, no); }, no); } catch (e) { no(); }
  }

  // ---------- TMDB: locandina, trama italiana, cast, trailer ----------
  var TM = 'https://api.themoviedb.org/3', TMD = S.get('tmdb', {}) || {}, tmJobs = {}, tmT = null, tmQ = [], tmN = 0;
  Object.keys(TMD).forEach(function (z) { if (!(Date.now() - TMD[z].at < 90 * DAY)) delete TMD[z]; }); S.set('tmdb', TMD); // i dati di TMDB non si possono tenere più di sei mesi
  function tmGet(path, q, key) {
    var k = key || keyOf('tm'), v4 = k.length > 60, p = copy({ language: 'it-IT' }, q); if (!v4) p.api_key = k; // due tipi di chiave: quella corta va nell'indirizzo
    return srcGet(TM + path + '?' + Object.keys(p).map(function (n) { return n + '=' + encodeURIComponent(p[n]); }).join('&'), v4 ? { key: k } : {}).then(json);
  }
  function tmK(x) { return x.tm || nwKey(x) + '|' + (x.k || '') + '|' + (x.y || ''); }
  function tmOf(x) { var r = TMD[tmK(x)]; return keyOf('tm') && r && Date.now() - r.at < 90 * DAY ? r : null; }
  function tmStale(x) { var r = tmOf(x); return !r || r.id && r.ol == null || Date.now() - r.at > (!r.id || !r.plot || !r.yt ? 1 : 30) * DAY; }
  /** Cerca il titolo giusto: nome identico e un solo candidato. Nel dubbio non si abbina niente. */
  async function tmFind(x) {
    var y = num(x.y), year = new Date().getFullYear(), ok = [], all = [], ks = x.k === 'film' ? ['movie'] : x.k === 'serie' ? ['tv'] : ['movie', 'tv'], i;
    function scan(k, r) {
      (r.results || []).forEach(function (z) {
        var ny = num(String(z.release_date || z.first_air_date || '').slice(0, 4)), same = [z.title, z.original_title, z.name, z.original_name].some(function (n) { return n && nwKey({ t: n }) === nwKey({ t: x.t }); }), later = /\d/.test(x.s || '') && !/\b1\b/.test(x.s); if (!same) return;
        all.push(z.id); if (y ? Math.abs(ny - y) < 2 : later || ny >= year - 1) ok.push(k + '/' + z.id);
      });
    }
    for (i = 0; i < ks.length; i++) scan(ks[i], await tmGet('/search/' + ks[i], { query: x.t, include_adult: 'false' }));
    return ok.length === 1 && (y || all.length === 1) ? ok[0] : ''; // senza anno basta un omonimo per non fidarsi
  }
  function rank(v) { return (v.iso_639_1 === 'it' ? 2 : 0) + (v.type === 'Trailer' ? 1 : 0); } // prima l'italiano, poi il trailer vero; a parità il primo della fonte
  async function tmRead(x) {
    var box = TMD, id = /^(movie|tv)\/\d+$/.test(x.tm || '') ? x.tm : await tmFind(x), r = { at: Date.now() };
    if (id) {
      var d = await tmGet('/' + id, { append_to_response: 'videos,credits', include_video_language: 'it,en' });
      var v = ((d.videos || {}).results || []).filter(function (z) { return z.site === 'YouTube' && /Trailer|Teaser/.test(z.type); }).reduce(function (m, z) { return !m || rank(z) > rank(m) ? z : m; }, null);
      r = { at: Date.now(), id: id, t: d.title || d.name || '', ot: d.original_title || d.original_name || '', ol: d.original_language || '', plot: d.overview || '', img: d.poster_path ? 'https://image.tmdb.org/t/p/w342' + d.poster_path : '', bd: d.backdrop_path ? 'https://image.tmdb.org/t/p/w1280' + d.backdrop_path : '', y: String(d.release_date || d.first_air_date || '').slice(0, 4), g: (d.genres || []).map(function (g) { return g.name; }).slice(0, 3), dur: d.runtime || 0, ns: d.number_of_seasons || 0, cast: ((d.credits || {}).cast || []).slice(0, 6).map(function (c) { return c.name; }).join(', '), yt: v ? v.key : '' };
    }
    if (TMD !== box) return r; // intanto la chiave è stata tolta
    TMD[tmK(x)] = r; var ks = Object.keys(TMD); if (ks.length > 900) ks.sort(function (a, b) { return TMD[a].at - TMD[b].at; }).slice(0, 200).forEach(function (z) { delete TMD[z]; });
    clearTimeout(tmT); tmT = setTimeout(function () { S.set('tmdb', TMD); }, 1500); return r; // se ne leggono tante di fila: si scrive una volta sola
  }
  function tmLoad(x) {
    var k = tmK(x); if (!keyOf('tm') || !tmStale(x)) return Promise.resolve();
    if (!tmJobs[k]) { tmJobs[k] = tmRead(x); var end = function () { delete tmJobs[k]; }; tmJobs[k].then(end, end); }
    return tmJobs[k];
  }
  /** Completa le carte che si vedono, quattro alla volta; done(x) quando una è pronta. */
  function fillIn(l, done) { if (keyOf('tm')) { tmQ = l.filter(tmStale).map(function (x) { return [x, done]; }).concat(tmQ).slice(0, 60); tmPump(); } }
  function tmPump() {
    while (tmN < 4 && tmQ.length) (function (j) { var end = function () { tmN--; tmPump(); }; tmN++; tmLoad(j[0]).then(function () { end(); j[1](j[0]); }, end); })(tmQ.shift());
  }
  function mins(n) { var h = Math.floor(n / 60), m = n % 60; return h ? h + ' h' + (m ? ' ' + pad2(m) + ' min' : '') : m + ' min'; }
  function trailer(key) { // apre l'app YouTube della TV; Indietro riporta qui
    function no() { toast('Non riesco ad aprire YouTube su questa TV', 4000); }
    if (T.lg) { lgOpen('youtube.leanback.v4', { contentTarget: 'https://www.youtube.com/tv?v=' + key }, no); return; }
    try {
      var c = new tizen.ApplicationControl('http://tizen.org/appcontrol/operation/default', null, null, null, [new tizen.ApplicationControlData('PAYLOAD', [JSON.stringify({ values: 'v=' + key })])]);
      tizen.application.launchAppControl(c, '9Ur5IzDKqV.TizenYouTube', function () {}, no);
    } catch (e) { no(); }
  }
  /** Scheda di una partita o di un programma. ch = canale delle liste dove va in onda, se si sa. */
  function EventSheet(s, x, ch) {
    var el, live = x.stop ? x.at <= Date.now() && x.stop > Date.now() : evState(x) === 'ora';
    return {
      crumb: s.nome, det: true,
      render: function (root) {
        el = root;
        el.innerHTML = '<div class="detail nw-sheet nw-ev"><div class="backdrop" style="background-image:' + T.cssUrl(x.im) + '"></div><div class="shade"></div><div class="inner"><div class="info">' +
          (x.h || x.a ? '<div class="nw-duel"><i style="background-image:' + T.cssUrl(x.h) + '"></i><i style="background-image:' + T.cssUrl(x.a) + '"></i></div>' : '') + '<h1>' + esc(x.t) + '</h1>' +
          '<div class="nw-when">' + esc(x.stop ? (live ? 'In onda ora, ' : evDay(x.at) + ', ') + 'dalle ' + hm(x.at) + ' alle ' + hm(x.stop) : evSay(x)) + '</div><div class="meta">' + [x.c, x.g ? x.g + 'ª giornata' : '', x.v].filter(Boolean).map(function (z) { return '<span>' + esc(z) + '</span>'; }).join('') + '</div>' +
          (x.plot ? '<div class="plot">' + esc(x.plot) + '</div>' : '') +
          '<div class="btns" data-g="btns" data-axis="h">' + (ch ? '<div class="btn primary f" data-a="ch">Apri ' + esc(ch.d.name) + '</div>' : '') + '<div class="btn' + (ch ? '' : ' primary') + ' f" data-a="app">Guarda su ' + esc(s.nome) + '</div><div class="btn f" data-a="find">Cerca nelle tue liste</div></div>' +
          '<div class="nw-src">' + (x.stop ? 'Programma dalla guida TV del tuo abbonamento.' : 'Data e ora italiane. Partita: TheSportsDB, letto ' + whenT(dataOf(s, 'partite').at || Date.now()) + '. ' + esc(gare().nota || '')) + '</div></div></div></div>';
      },
      onOk: function (f) { var a = f.getAttribute('data-a'); if (a === 'ch') T.play(ch); else if (a === 'app') openApp(s); else T.push(T.Search(x.t.split(' - ')[0])); }
    };
  }
  /** I dati di una scheda già pronti da mostrare; err = perché TMDB non ha risposto. */
  function sheetOf(s, x, err) {
    var m = tmOf(x) || {}, i = info(x), cast = x.cast || m.cast, no = [], wait = !!tmJobs[tmK(x)];
    [[i.plot, 'trama'], [i.date, 'anno'], [i.genre, 'genere'], [i.len, 'durata'], [cast, 'cast'], [m.yt, 'trailer']].forEach(function (z) { if (!z[0]) no.push(z[1]); });
    return { t: i.t, back: i.back, tall: i.tall, plot: i.plot, cast: cast || '', yt: m.yt || '', url: x.url || '', meta: [x.s, i.date, i.genre, i.len].filter(Boolean),
      when: x.d ? whenLine(x) : x.n ? 'Numero ' + x.n + ' in Italia' : '',
      why: !no.length ? '' : wait ? 'Cerco gli altri dati…' : !keyOf('tm') ? 'Con la chiave gratuita di TMDB si vedono anche: ' + no.join(', ') + '.' : err ? 'TMDB non si legge (' + err + '). Mancano: ' + no.join(', ') + '.' : 'Non disponibile: ' + no.join(', ') + '.',
      src: m.id ? 'Trama, cast e immagini: TMDB, letto ' + whenT(m.at) + '.' : '', names: i.names, noKey: !keyOf('tm') && no.length > 0 };
  }
  /** Scheda di un titolo nuovo o in arrivo. */
  function Sheet(s, x, own) { // own = lo stesso titolo nelle liste dell'utente, se c'è
    var el, err = '';
    function draw() {
      var m = tmOf(x) || {}, wait = !!tmJobs[tmK(x)], p = x.img && !x.w ? x.img : m.img || x.img, wide = !!p && p === x.img && !!x.w, bd = m.bd || (x.w ? x.img : ''), dur = x.dur || m.dur, ns = x.ns || m.ns, g = (x.g && x.g.length ? x.g : m.g) || [], plot = x.plot || m.plot, cast = x.cast || m.cast, y = x.y || m.y, no = [];
      function miss(v, n) { if (!v) no.push(n); return v; }
      miss(plot, 'trama'); miss(y, 'anno'); miss(g.length, 'genere'); miss(dur || ns, 'durata'); miss(cast, 'cast'); miss(m.yt, 'trailer');
      var miss1 = no.length ? no.join(', ') : '', why = !miss1 ? '' : wait ? 'Cerco gli altri dati…' : !keyOf('tm') ? 'Con la chiave gratuita di TMDB si vedono anche: ' + miss1 + '.' : err ? 'TMDB non si legge (' + esc(err) + '). Mancano: ' + miss1 + '.' : 'Non disponibile: ' + miss1 + '.';
      el.innerHTML = '<div class="detail nw-sheet"><div class="backdrop" style="background-image:' + T.cssUrl(fitPic(bd, 1280)) + '"></div><div class="shade"></div><div class="inner">' +
        '<div class="nw-cover' + (wide || !p ? ' wide' : '') + '"><span>' + esc(nameOf(x)) + '</span>' + (p ? '<i style="background-image:' + T.cssUrl(fitPic(p, 640)) + '"></i>' : '') + '</div><div class="info"><h1>' + esc(nameOf(x)) + '</h1>' +
        '<div class="nw-when">' + esc([s.nome, x.d ? whenLine(x).replace(/^./, function (c) { return c.toLowerCase(); }) : x.n ? 'numero ' + x.n + ' in classifica' : ''].filter(Boolean).join(': ')) + '</div>' +
        '<div class="meta">' + [x.s, y, g.join(', '), dur ? mins(dur) : ns ? (ns === 1 ? '1 stagione' : ns + ' stagioni') : ''].filter(Boolean).map(function (z) { return '<span>' + esc(z) + '</span>'; }).join('') + '</div>' +
        (plot ? '<div class="plot">' + esc(plot) + '</div>' : '') + (cast ? '<div class="people">Con: ' + esc(cast) + '</div>' : '') + (why ? '<div class="people no">' + why + '</div>' : '') +
        '<div class="btns" data-g="btns" data-axis="h"><div class="btn primary f" data-a="find">' + (own ? 'Guarda dalle tue liste' : 'Cerca nelle tue liste') + '</div><div class="btn f" data-a="app">Guarda su ' + esc(s.nome) + '</div>' + (m.yt ? '<div class="btn f" data-a="yt">Trailer</div>' : '') + (!keyOf('tm') && miss1 ? '<div class="btn f" data-a="keys">Chiavi gratuite</div>' : '') + '</div>' +
        '<div class="nw-src">' + (x.url ? 'Pagina del titolo: ' + esc(x.url.replace(/^https:\/\/(www\.)?/, '').replace(/\?.*$/, '')) + '<br>' : '') + (m.id ? 'Trama, cast e immagini: TMDB, letto ' + whenT(m.at) + '.' : '') + '</div></div></div></div>';
    }
    function again() { if (!el || !el.parentNode) return; var here = T.top() && T.top().el === el, a = here && T.cur() ? T.cur().getAttribute('data-a') : 'find'; draw(); if (here) T.setFocus($('[data-a="' + a + '"]', el) || $('.btn.f', el)); }
    function load() { err = ''; tmLoad(x).then(again, function (e) { err = e.message; again(); }); }
    return {
      crumb: s.nome, det: true,
      render: function (root) { el = root; load(); draw(); },
      resume: function (e) { load(); draw(); e.focus = null; },
      onOk: function (f) {
        var a = f.getAttribute('data-a'), m = tmOf(x) || {};
        if (a === 'find') T.push(own ? T.detail(own) : T.Search(nameOf(x))); else if (a === 'app') openApp(s); else if (a === 'yt') trailer(m.yt); else if (a === 'keys') T.push(Keys());
      }
    };
  }

  // ---------- chiavi gratuite ----------
  var KEYS = [['sa', 'Streaming Availability', 'novità, uscite, scadenze e Top 10 di quasi tutte le piattaforme in abbonamento'], ['tm', 'TMDB', 'locandine, trame italiane, cast e trailer']];
  function forget(k) { // chiave tolta: spariscono anche i suoi dati
    if (k === 'tm') { TMD = {}; S.set('tmdb', TMD); S.set('tmLists', null); S.set('tmFilms', null); }
    SVC.forEach(function (s) { (k === 'tm' ? ['cat', 'tmu'] : ['sa']).forEach(function (z) { var id = srcId(s, z); delete NWD[id]; S.set('n:' + id, null); }); });
  }
  var gen = 0; // cambia quando si tolgono le chiavi: una prova ancora in corso non deve rimetterle
  /** Prova una chiave e la salva solo se funziona. Restituisce la frase da mostrare. */
  async function tryKey(k, v, g) {
    try {
      if (k === 'sa') { var u = saUse(); u.n++; u.k++; S.set('saUse', u); json(await srcGet(SA + '/countries/it', { key: v })); } // la prova si conta, ma non si ferma al limite del mese
      else await tmGet('/configuration', {}, v);
    } catch (e) { return e.st === 401 || e.st === 403 ? 'la chiave non è valida, non l’ho salvata.' : 'non riesco a provarla (' + e.message + '), non l’ho salvata.'; }
    if (g !== gen) return 'annullata, non l’ho salvata.';
    S.set('key.' + k, v); SVC.forEach(function (s) { var o = dataOf(s, k === 'sa' ? 'sa' : 'cat'); delete o.tried; delete o.err; });
    redraw(); return 'funziona.';
  }
  function Keys() {
    var el, say = {}, busy = false, hand = false;
    function pc() { return String(S.get('pc', T.PC)).replace(/^https?:\/\//, '').replace(/\/+$/, ''); }
    function draw(a) {
      el.innerHTML = '<div class="form nw-keys"><h1>Chiavi gratuite</h1><p class="lead">Servono due chiavi, le stesse del telefono. Restano solo su questa TV.</p>' +
        KEYS.map(function (k) {
          var on = !!keyOf(k[0]);
          return '<div class="nw-key"><div><b>' + k[1] + '</b> <span class="' + (on ? 'yes' : '') + '">' + (on ? 'collegata' : 'non collegata') + '</span><p>Serve per ' + k[2] + '.</p>' + (say[k[0]] ? '<p class="say">' + k[1] + ': ' + esc(say[k[0]]) + '</p>' : '') + '</div>' +
            (hand ? '<div data-g="i' + k[0] + '"><input class="input f" id="k-' + k[0] + '" autocomplete="off" placeholder="' + (on ? 'Scrivi una chiave nuova' : 'Scrivi la chiave') + '"></div>' : '') + '</div>';
        }).join('') +
        (hand ? '' : '<div class="nw-pc" data-g="ipc"><label>Indirizzo del computer</label><input class="input f" id="k-pc" autocomplete="off" value="' + esc(pc()) + '"></div>') +
        '<div class="btns" data-g="kb" data-axis="h">' + (hand ? '<div class="btn primary f" data-a="save">' + (busy ? 'Provo…' : 'Salva e prova') + '</div><div class="btn f" data-a="hand">Annulla</div>' : '<div class="btn primary f" data-a="pc">' + (busy ? 'Importo…' : 'Prendile dal computer') + '</div><div class="btn f" data-a="hand">Scrivile qui</div>' + (keyOf('sa') || keyOf('tm') ? '<div class="btn f" data-a="off">Togli le chiavi</div>' : '')) + '</div>' +
        '<p class="nw-err">' + esc(say.pc || '') + '</p><div class="note">Sul computer apri la pagina «Chiavi per la TV», incolla le chiavi e poi scrivi qui il codice di 4 cifre che ti mostra.<br>Questo prodotto usa l’API di TMDB ma non è approvato né certificato da TMDB. Novità e classifiche con licenza: Streaming Availability di Movie of the Night.</div></div>';
      if (a) T.setFocus($('[data-a="' + a + '"]', el) || $('.f', el));
    }
    function alive() { return el && el.parentNode; }
    function here(a) { if (!alive()) return; if (T.top().el === el) draw(a); else draw(); }
    async function save(v) { // restituisce le chiavi non salvate
      var g = gen, ko = [], i, k;
      for (i = 0; i < KEYS.length; i++) { k = KEYS[i][0]; if (v[k]) { say[k] = await tryKey(k, v[k], g); if (say[k] !== 'funziona.') ko.push(k); } }
      return ko;
    }
    function fromPc(code) {
      busy = true; say = {}; here('pc');
      T.getJson('http://' + pc() + '/chiavi?codice=' + code, 10000).then(function (d) {
        var v = {}; KEYS.forEach(function (k) { if (typeof d[k[0]] === 'string' && d[k[0]]) v[k[0]] = d[k[0]].trim(); });
        if (!Object.keys(v).length) throw new Error('Il computer non ha mandato nessuna chiave');
        return save(v).then(function (ko) { if (!ko.length) T.getJson('http://' + pc() + '/chiavi?ok=1&codice=' + code, 10000).catch(function () {}); }); // tutto salvato: il computer può dimenticarle
      }).catch(function (e) { say.pc = e.name === 'SyntaxError' || e.message === 'Server non raggiungibile' || e.message === 'Il server non risponde' ? 'Non trovo il computer a ' + pc() + ': controlla l’indirizzo e che la pagina «Chiavi per la TV» sia aperta.' : e.message; }).then(function () { busy = false; here('pc'); });
    }
    return {
      crumb: 'Chiavi gratuite',
      render: function (root) { el = root; draw(); },
      initial: function () { return $('.btn.f', el); },
      onOk: function (f) {
        var a = f.getAttribute('data-a');
        if (f.tagName === 'INPUT') { f.focus(); return; }
        if (busy) return;
        if (a === 'hand') { hand = !hand; say = {}; draw(hand ? 'save' : 'hand'); if (hand) T.setFocus($('.input', el)); }
        else if (a === 'pc') {
          var at = $('#k-pc', el).value.trim().replace(/^https?:\/\//, '').replace(/\/.*$/, ''); if (!at) { toast('Scrivi l’indirizzo del computer'); return; }
          S.set('pc', /:\d+$/.test(at) ? at : at + ':8080');
          T.push(T.PinPad('Codice di 4 cifre', function (p) { setTimeout(function () { fromPc(p); }, 0); return true; }));
        }
        else if (a === 'off') { gen++; KEYS.forEach(function (k) { S.set('key.' + k[0], ''); forget(k[0]); }); say = {}; toast('Chiavi tolte da questa TV'); redraw(); draw('hand'); }
        else if (a === 'save') {
          var v = {}; KEYS.forEach(function (k) { var t = $('#k-' + k[0], el).value.trim(); if (t) v[k[0]] = t; });
          if (!Object.keys(v).length) { toast('Scrivi almeno una chiave'); return; }
          busy = true; say = {}; f.textContent = 'Provo…'; save(v).then(function (ko) { // quelle non salvate restano scritte: col telecomando sono lunghe da rifare
            busy = false; hand = ko.length > 0; here(hand ? 'save' : 'hand');
            if (hand && alive()) ko.forEach(function (k) { $('#k-' + k, el).value = v[k]; });
          });
        }
      }
    };
  }

  function forScreen(pf) { return svcOf(SCREEN[pf] || pf) || SVC.filter(function (s) { return s.scheda === pf; })[0]; }
  /** Lavoro in sottofondo, con l'app aperta e mai durante la visione: poco dopo l'avvio e poi ogni ora si rileggono le fonti scadute.
      Quella con le richieste contate si legge solo aprendo la pagina. Ad app chiusa la TV non permette di lavorare. */
  function plan() {
    if (document.body.classList.contains('playing')) { setTimeout(plan, 300000); return; }
    var todo = [], now = Date.now(); setTimeout(plan, 36e5);
    SVC.forEach(function (s) { srcsOf(s).forEach(function (k) { var o = dataOf(s, k); if (k !== 'sa' && k !== 'rakuten' && k !== 'partite' && srcOn(k) && (k !== 'cat' || s.fonti.storico) && (o.err || now - (o.at || 0) > srcDef(s, k).ttl * 36e5) && now - (o.tried || 0) > 36e5) todo.push([s, k]); }); });
    (function next() { var j = todo.shift(); if (j && !document.body.classList.contains('playing')) srcLoad(j[0], j[1]).then(next); })(); // una per volta
  }
  if (SVC.length) setTimeout(plan, 20000);
  function busy(s) { return srcsOf(s).some(function (k) { return jobs[srcId(s, k)]; }); }
  function screenOf(s) { return s.scheda || Object.keys(SCREEN).filter(function (k) { return SCREEN[k] === s.id; })[0] || s.id; }
  return {
    Keys: Keys, Sheet: Sheet, EventSheet: EventSheet, evSay: evSay, evState: evState, hm: hm, evDay: evDay, has: function (pf) { return !!forScreen(pf); }, of: forScreen, list: function () { return SVC.map(function (s) { return [screenOf(s), s.nome]; }); },
    sheet: sheetOf, hasKey: function (k) { return !!keyOf(k); }, tryKey: function (k, v) { return tryKey(k, v, gen); }, dropKey: function (k) { gen++; S.set('key.' + k, ''); forget(k); redraw(); },
    sections: sections, load: newsLoad, busy: busy, info: info, kind: kindLine, key: nwKey, fillIn: fillIn, read: tmLoad, ready: function (x) { return !keyOf('tm') || !tmStale(x); }, openApp: openApp, noKeys: function (s) { return srcsOf(s).some(function (k) { return !srcOn(k); }); },
    test: { SRC: SRC, info: info, srcLoad: srcLoad, data: function () { return NWD; }, svc: SVC, crSeason: crSeason, dIt: dIt, topData: topData, topCards: topCards, sections: sections, tmFind: tmFind, catSrc: catSrc }
  };
};
