import { describe, it } from "node:test"
import assert from "node:assert/strict"
import { Resampler, SpeechSplitter, encodeWav, speechLevel } from "../../app/javascript/utils/speech_audio.mjs"

const RATE = 16000
const tone = (seconds, amplitude = 0.2) =>
  Float32Array.from({ length: Math.round(seconds * RATE) }, (_, i) => amplitude * Math.sin(i * 0.15))
const silence = (seconds) => tone(seconds, 0.001)

const split = (...parts) => {
  const pieces = []
  const splitter = new SpeechSplitter((piece) => pieces.push(piece.length / RATE))
  for (const part of parts) {
    for (let i = 0; i < part.length; i += 1365) splitter.push(part.slice(i, i + 1365))
  }
  const live = pieces.length
  splitter.finish()
  return { pieces, live }
}

const near = (actual, expected, tolerance) =>
  assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} isn't within ${tolerance} of ${expected}`)

describe("SpeechSplitter", () => {
  it("sends a piece at a pause, while the recording goes on", () => {
    const { pieces, live } = split(silence(1), tone(5), silence(2.7), tone(3), silence(0.2))
    assert.equal(live, 1)
    assert.equal(pieces.length, 2)
    near(pieces[0], 5.95, 0.2) // up to 0.6 s before the first sound, the speech, 0.5 s of the pause
    near(pieces[1], 3.65, 0.2)
  })

  it("doesn't end a sentence when the speaker stops to think", () => {
    assert.equal(split(tone(1.5), silence(2), tone(1.5)).pieces.length, 1)
    assert.equal(split(tone(10), silence(2), tone(3)).pieces.length, 1)
  })

  it("cuts a long piece at a short pause", () => {
    assert.equal(split(tone(26), silence(0.5), tone(2)).live, 1)
  })

  it("sends nothing for silence or a click", () => {
    assert.deepEqual(split(silence(20)).pieces, [])
    assert.deepEqual(split(silence(1), tone(0.06), silence(3)).pieces, [])
  })

  it("cuts someone who never pauses, and loses nothing", () => {
    const { pieces } = split(tone(60))
    assert.ok(pieces.length >= 2)
    assert.ok(Math.max(...pieces) <= 30)
    near(pieces.reduce((sum, seconds) => sum + seconds, 0), 60, 0.05)
  })

  it("hears quiet speech and isn't fooled by a steady fan", () => {
    assert.equal(split(silence(1), tone(2, 0.012), silence(1.5)).pieces.length, 1)
    assert.deepEqual(split(tone(10, 0.02)).pieces.length <= 1, true)
  })
})

describe("SpeechSplitter, while a piece is being spoken", () => {
  it("offers the piece so far, and nothing in silence", () => {
    const splitter = new SpeechSplitter(() => {})
    splitter.push(silence(1))
    assert.equal(splitter.spoken, 0)
    splitter.push(tone(2))
    near(splitter.spoken, 2, 0.05)
    near(splitter.current.length / RATE, 2.45, 0.2)
    assert.equal(splitter.pausing, false)
    splitter.push(silence(1.2))
    assert.equal(splitter.pausing, true)
    near(splitter.current.length / RATE, 2.95, 0.2) // only 0.5 s of the pause
    splitter.push(silence(1.5))
    assert.equal(splitter.spoken, 0)
  })
})

describe("speechLevel", () => {
  it("goes from silence to loud speech", () => {
    assert.equal(speechLevel(new Float32Array(100)), 0)
    assert.equal(speechLevel(tone(0.1, 1)), 1)
    near(speechLevel(tone(0.1, 0.05)), 0.6, 0.1)
  })
})

describe("Resampler", () => {
  for (const from of [44100, 48000, 16000]) {
    it(`turns ${from} Hz into 16 kHz across blocks`, () => {
      const resampler = new Resampler(from)
      const input = Float32Array.from({ length: from }, (_, i) => Math.sin((2 * Math.PI * 200 * i) / from))
      const output = []
      for (let i = 0; i < input.length; i += 128) output.push(...resampler.push(input.slice(i, i + 128)))

      near(output.length, RATE, 2)
      output.forEach((sample, i) => near(sample, Math.sin((2 * Math.PI * 200 * i) / RATE), 0.1))
    })
  }
})

describe("encodeWav", () => {
  it("writes a 16-bit mono header and clipped samples", () => {
    const view = new DataView(encodeWav(Float32Array.from([0, 1, -2])))
    const text = (offset, length) => String.fromCharCode(...new Uint8Array(view.buffer, offset, length))
    assert.equal(text(0, 4) + text(8, 8) + text(36, 4), "RIFFWAVEfmt data")
    assert.equal(view.getUint32(24, true), RATE)
    assert.equal(view.getUint32(40, true), 6)
    assert.deepEqual([44, 46, 48].map((offset) => view.getInt16(offset, true)), [0, 32767, -32767])
  })
})
