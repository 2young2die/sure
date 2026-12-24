// `text` as it's added after `existing`: with a space, unless one is there already.
export function joinDictation(existing, text) {
  return existing === "" || /\s$/.test(existing) ? text : ` ${text}`;
}

const words = (text) => text.split(/\s+/).filter(Boolean);
const PUNCTUATION = /[.,;:!?…]+$/u;
const bare = (word) => word.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
const startsWith = (list, start) => start.every((word, index) => index < list.length && bare(word) === bare(list[index]));

// Keeps the preview from changing under the reader's eyes. Each transcription of an unfinished
// sentence guesses its last words anew, so a word is shown once two transcriptions in a row agree
// on it, and then stays as it is until the sentence's final text.
export class SteadyPreview {
  constructor() {
    this.clear();
  }

  // What to show after the transcription `text`, or null for no change. `pausing`: the recording
  // ended in a pause, so its last words are whole and needn't wait for a second transcription.
  next(text, { pausing = false } = {}) {
    const heard = words(text);
    let agreed = 0;
    while (agreed < Math.min(heard.length, this.heard.length) && bare(heard[agreed]) === bare(this.heard[agreed])) agreed++;
    this.heard = heard;

    const steady = pausing ? heard : heard.slice(0, agreed);
    if (steady.length === 0 || startsWith(this.shown, steady)) return null;

    if (startsWith(steady, this.shown)) {
      const kept = this.shown.length;
      // The comma or full stop after the last word shown is known now that another word follows.
      if (kept > 0) this.shown[kept - 1] += steady[kept - 1].match(PUNCTUATION)?.[0] ?? "";
      this.shown.push(...steady.slice(kept));
    } else {
      this.shown = steady.slice();
    }
    // A pause isn't the end of the sentence yet.
    this.shown.push(this.shown.pop().replace(PUNCTUATION, ""));
    return this.shown.join(" ");
  }

  clear() {
    this.heard = [];
    this.shown = [];
  }
}

// Where the preview of the sentence being spoken stands in the chat box, so a better transcription
// can replace it while the person edits the text around it. Once they change the preview itself it
// is theirs: it stays, and only what they said after it is still added.
export class DictationDraft {
  constructor() {
    this.value = "";
    this.clear();
  }

  // The box now holds `value`. Called for every edit, so each one can be told apart.
  sync(value) {
    const before = this.value;
    this.value = value;
    if (this.start === null || value === before) return;

    const shorter = Math.min(before.length, value.length);
    let from = 0;
    while (from < shorter && before[from] === value[from]) from++;
    let kept = 0;
    while (kept < shorter - from && before[before.length - 1 - kept] === value[value.length - 1 - kept]) kept++;
    const to = before.length - kept;

    if (to <= this.start) {
      this.start += value.length - before.length;
    } else if (from < this.start + this.text.length) {
      const taken = words(this.text).length;
      this.clear();
      this.taken = taken;
    }
  }

  // The edit that shows `text` as the preview, or null when the person has taken it over.
  preview(value, text) {
    this.sync(value);
    return this.taken ? null : this.#replace(text);
  }

  // The edit that puts the sentence's final `text` in place, or null when nothing is left to add.
  settle(value, text) {
    this.sync(value);
    const rest = this.taken ? words(text).slice(this.taken).join(" ") : text;
    const edit = rest ? this.#replace(rest) : null;
    this.clear();
    return edit;
  }

  clear() {
    this.start = null;
    this.text = "";
    this.taken = 0; // words of the preview the person has taken over
  }

  #replace(text) {
    const start = this.start ?? this.value.length;
    const end = start + this.text.length;
    const spoken = joinDictation(this.value.slice(0, start), text);

    this.value = this.value.slice(0, start) + spoken + this.value.slice(end);
    this.start = start;
    this.text = spoken;
    return { start, end, text: spoken };
  }
}
