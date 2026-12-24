export const SPEECH_SAMPLE_RATE = 16000;

const FRAME = SPEECH_SAMPLE_RATE / 50; // 20 ms
const frames = (seconds) => Math.round(seconds * 50);

const PRE_ROLL = frames(0.3); // kept before speech starts, so its first sound isn't cut off
const MIN_SPEECH = frames(0.2); // less than this is a click or a cough
const MAX_PIECE = frames(30);
const TRAILING_SILENCE = frames(0.5); // sent after the last word: models invent words in long silence
const HARD_CUT_WINDOW = frames(3);

// How long a pause ends a piece. Someone thinking in the middle of a sentence is still in that
// sentence, and cutting there would end it with a full stop. Only a piece near the maximum is cut
// at a short pause, as the alternative is a cut inside a word.
const pauseFor = (length) => {
  if (length >= frames(25)) return frames(0.4);
  if (length >= frames(15)) return frames(1);
  return frames(2.5);
};

const loudness = (samples) => Math.sqrt(samples.reduce((sum, value) => sum + value * value, 0) / samples.length);

// How loud `samples` sound, from 0 (a quiet room, -50 dB) to 1 (loud speech, -15 dB).
export const speechLevel = (samples) =>
  Math.max(0, Math.min(1, (20 * Math.log10(loudness(samples) + 1e-9) + 50) / 35));

// Brings the microphone's sample rate down to 16 kHz, averaging the samples each output sample
// covers. Fed in blocks; what doesn't fill an output sample waits for the next block.
export class Resampler {
  constructor(fromRate) {
    this.ratio = fromRate / SPEECH_SAMPLE_RATE;
    this.rest = new Float32Array(0);
    this.position = 0; // of the next output sample, in input samples
  }

  push(block) {
    if (this.ratio === 1) return block;

    const input = new Float32Array(this.rest.length + block.length);
    input.set(this.rest);
    input.set(block, this.rest.length);

    const output = [];
    while (this.position + Math.max(this.ratio, 1) <= input.length) {
      const start = Math.floor(this.position);
      const end = Math.max(start + 1, Math.floor(this.position + this.ratio));
      let sum = 0;
      for (let i = start; i < end; i++) sum += input[i];
      output.push(sum / (end - start));
      this.position += this.ratio;
    }

    const used = Math.min(Math.floor(this.position), input.length);
    this.rest = input.slice(used);
    this.position -= used;
    return Float32Array.from(output);
  }
}

// Cuts 16 kHz speech into pieces at the speaker's pauses and drops silence, so each piece can
// be transcribed while the person is still talking.
export class SpeechSplitter {
  constructor(onPiece) {
    this.onPiece = onPiece;
    this.rest = new Float32Array(0);
    this.noise = 0.01;
    this.#reset([]);
  }

  push(samples) {
    const input = new Float32Array(this.rest.length + samples.length);
    input.set(this.rest);
    input.set(samples, this.rest.length);

    let offset = 0;
    for (; offset + FRAME <= input.length; offset += FRAME) {
      this.#add(input.slice(offset, offset + FRAME));
    }
    this.rest = input.slice(offset);
  }

  // The recording is over: whatever was said since the last pause is the last piece.
  finish() {
    if (this.speech >= MIN_SPEECH) this.#emit(this.#spokenFrames());
    this.rest = new Float32Array(0);
    this.#reset([]);
  }

  // Seconds of speech in the piece being spoken.
  get spoken() {
    return this.speech >= MIN_SPEECH ? this.speech / 50 : 0;
  }

  // The piece being spoken, as far as it goes.
  get current() {
    return this.#join(this.#spokenFrames());
  }

  // Whether the speaker is pausing, so `current` ends with a whole word.
  get pausing() {
    return this.silence >= PRE_ROLL;
  }

  #add(samples) {
    const level = loudness(samples);
    // The quietest recent level is the room's noise: falls at once, rises slowly.
    this.noise = Math.min(level, this.noise + 0.00002);
    const speaking = level > Math.min(Math.max(this.noise * 3, 0.004), 0.03);

    this.frames.push({ samples, level });
    if (speaking) {
      this.speech += 1;
      this.silence = 0;
    } else {
      this.silence += 1;
    }

    if (this.speech < MIN_SPEECH) {
      // Nothing said yet, or only a click: keep just enough to not lose the first sound.
      if (this.silence >= PRE_ROLL) this.#reset(this.frames.slice(-PRE_ROLL));
    } else if (this.silence >= pauseFor(this.frames.length)) {
      this.#emit(this.#spokenFrames());
      this.#reset(this.frames.slice(-Math.min(this.silence, PRE_ROLL)));
    } else if (this.frames.length >= MAX_PIECE) {
      this.#cutAtQuietest();
    }
  }

  // Someone talking without a pause: cut where the last seconds are quietest.
  #cutAtQuietest() {
    let cut = this.frames.length - 1;
    for (let i = cut; i > this.frames.length - HARD_CUT_WINDOW; i--) {
      if (this.frames[i].level < this.frames[cut].level) cut = i;
    }
    this.#emit(this.frames.slice(0, cut));
    const remaining = this.frames.slice(cut);
    this.#reset(remaining);
    this.speech = remaining.length;
  }

  #spokenFrames() {
    return this.frames.slice(0, this.frames.length - Math.max(0, this.silence - TRAILING_SILENCE));
  }

  #emit(pieceFrames) {
    this.onPiece(this.#join(pieceFrames));
  }

  #join(pieceFrames) {
    const piece = new Float32Array(pieceFrames.length * FRAME);
    pieceFrames.forEach((frame, index) => piece.set(frame.samples, index * FRAME));
    return piece;
  }

  #reset(kept) {
    this.frames = kept;
    this.speech = 0;
    this.silence = 0;
  }
}

// 16-bit mono WAV, the format every speech server takes.
export function encodeWav(samples, sampleRate = SPEECH_SAMPLE_RATE) {
  const view = new DataView(new ArrayBuffer(44 + samples.length * 2));
  const text = (offset, value) => {
    for (let i = 0; i < value.length; i++) view.setUint8(offset + i, value.charCodeAt(i));
  };

  text(0, "RIFF");
  view.setUint32(4, 36 + samples.length * 2, true);
  text(8, "WAVEfmt ");
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, 1, true); // mono
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  text(36, "data");
  view.setUint32(40, samples.length * 2, true);
  samples.forEach((sample, index) => {
    view.setInt16(44 + index * 2, Math.max(-1, Math.min(1, sample)) * 0x7fff, true);
  });
  return view.buffer;
}
