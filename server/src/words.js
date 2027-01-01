// The words nobody may use on Ski Apex where other people read them: the name of an account, and
// what a place to meet is called. A short list of what is plainly an insult, a slur or obscene, in
// Italian and in English, and not a word more: a name refused by mistake is a person turned away,
// and what gets past is what the reports are for.

/// Said in more than one word as well ("porco dio"): refused written together or apart.
const PHRASES = [
  'porcodio', 'dioporco', 'diocane', 'porcamadonna', 'vaffanculo', 'testadicazzo', 'figliodiputtana', 'rottinculo',
  'heilhitler', 'siegheil',
];

/// Refused wherever they are, inside a longer word too: nobody's name has them. The phrases
/// above are not here: written as one word with no spaces, as the name of an account is, they
/// are inside innocent ones ("StudioCanepa", "RadioCanelli").
const ANYWHERE = [
  'fuck', 'nigger', 'nigga', 'faggot', 'bitch', 'whore', 'asshole', 'cocksuck', 'pedophil', 'paedophil', 'hitler',
  'fanculo', 'stronz', 'coglion', 'minchia', 'mignott', 'sborr', 'ricchion', 'culatton', 'bagascia',
  'succhiacazz', 'pedofil', 'stuprator',
];

/// Refused only as a word of their own: inside a longer one they are surnames, places and
/// plain words (Cazzola, Troiano, Ignazio, Scunthorpe, fisioterapista, puttanesca, AfroCity).
/// "Troia" is not here at all: it is a surname and a town.
const ALONE = new Set([
  'cazzo', 'cazzi', 'merda', 'merde', 'troie', 'culo', 'zoccola', 'zoccole', 'pompino', 'pompini', 'stupro',
  'puttana', 'puttane', 'frocio', 'froci', 'frocia',
  'cunt', 'cunts', 'shit', 'slut', 'sluts', 'nazi', 'nazis', 'porn', 'porno', 'kkk', 'rapist', 'rapists',
]);

/// Digits and signs written in place of letters.
const LOOKALIKE = { 0: 'o', 1: 'i', 3: 'e', 4: 'a', 5: 's', 7: 't', '@': 'a', $: 's' };

/// Whether a name or a label has one of those words: without accents, whatever the case, and
/// with the digits written for letters read as letters.
export function objectionable(text) {
  const plain = String(text).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    .replace(/[013457@$]/g, c => LOOKALIKE[c]);
  const words = plain.split(/[^a-z]+/).filter(Boolean);
  if (words.some(w => ALONE.has(w) || ANYWHERE.some(bad => w.includes(bad)))) return true;
  const joined = words.join('');
  // Spelled out a letter or two at a time ("f.u.c.k"): read as the one word it is.
  if (words.length > 2 && words.every(w => w.length <= 2) && (ALONE.has(joined) || ANYWHERE.some(bad => joined.includes(bad)))) return true;
  // In more than one word: from where a word begins to where a word ends, so that "studio
  // canepa" is not read as what is between its two words.
  const edges = new Set([0]);
  let at = 0;
  for (const w of words) edges.add(at += w.length);
  return PHRASES.some(bad => {
    for (let i = joined.indexOf(bad); i >= 0; i = joined.indexOf(bad, i + 1)) {
      if (edges.has(i) && edges.has(i + bad.length)) return true;
    }
    return false;
  });
}
