import { describe, it } from "node:test"
import assert from "node:assert/strict"
import { DictationDraft, SteadyPreview, joinDictation } from "../../app/javascript/utils/dictation_draft.mjs"

const apply = (value, edit) => (edit ? value.slice(0, edit.start) + edit.text + value.slice(edit.end) : value)

const box = (value = "") => {
  const draft = new DictationDraft()
  return {
    value,
    edit(next) { this.value = next; draft.sync(next) },
    preview(text) { this.value = apply(this.value, draft.preview(this.value, text)) },
    settle(text) { this.value = apply(this.value, draft.settle(this.value, text)) },
  }
}

describe("DictationDraft", () => {
  it("replaces each preview with the next and with the final text", () => {
    const chat = box("Bitte:")
    chat.preview("Wie fiel")
    assert.equal(chat.value, "Bitte: Wie fiel")
    chat.preview("Wie viel habe")
    chat.settle("Wie viel habe ich?")
    chat.preview("Und")
    chat.settle("Und du?")
    assert.equal(chat.value, "Bitte: Wie viel habe ich? Und du?")
  })

  it("keeps edits before and after the preview", () => {
    const chat = box("Halo")
    chat.preview("schöne")
    chat.edit("Hallo schöne")
    chat.edit("Hallo schöne!")
    chat.settle("schöne Welt")
    assert.equal(chat.value, "Hallo schöne Welt!")
  })

  it("leaves a changed preview alone and adds only what was said after it", () => {
    const chat = box()
    chat.preview("Hallo Weld")
    chat.edit("Hallo Welt")
    chat.preview("Hallo Weld wie geht")
    assert.equal(chat.value, "Hallo Welt")
    chat.settle("Hallo Weld wie geht es")
    assert.equal(chat.value, "Hallo Welt wie geht es")
    chat.preview("Neu")
    assert.equal(chat.value, "Hallo Welt wie geht es Neu")
  })

  it("starts over in a box that was emptied", () => {
    const chat = box()
    chat.preview("Hallo")
    chat.edit("")
    chat.settle("Hallo")
    assert.equal(chat.value, "")
    chat.settle("Welt")
    assert.equal(chat.value, "Welt")
  })

  it("keeps the preview when the final text is empty", () => {
    const chat = box()
    chat.preview("Ja")
    chat.settle("")
    assert.equal(chat.value, "Ja")
  })
})

describe("SteadyPreview", () => {
  it("shows a word once two transcriptions agree on it", () => {
    const steady = new SteadyPreview()
    assert.equal(steady.next("Wie fiel"), null)
    assert.equal(steady.next("Wie viel habe"), "Wie")
    assert.equal(steady.next("Wie viel habe ich."), "Wie viel habe")
    assert.equal(steady.next("Wie viel Habe ich im"), "Wie viel habe ich")
  })

  it("doesn't end the sentence at a pause, and goes on after it", () => {
    const steady = new SteadyPreview()
    assert.equal(steady.next("Ich habe gestern.", { pausing: true }), "Ich habe gestern")
    assert.equal(steady.next("Ich habe gestern."), null)
    assert.equal(steady.next("Ich habe gestern bei Rewe"), null)
    assert.equal(steady.next("Ich habe gestern bei Rewe ein"), "Ich habe gestern bei Rewe")
  })

  it("holds still through a single stray transcription but takes a repeated correction", () => {
    const steady = new SteadyPreview()
    steady.next("Zwei und", { pausing: true })
    assert.equal(steady.next("22 Euro"), null)
    assert.equal(steady.next("Zwei und zwanzig"), null)
    assert.equal(steady.next("22 Euro bitte"), null)
    assert.equal(steady.next("22 Euro bitte sehr"), "22 Euro bitte")
  })

  it("puts in the full stop when another sentence follows", () => {
    const steady = new SteadyPreview()
    steady.next("Hallo.", { pausing: true })
    assert.equal(steady.next("Hallo. Und du", { pausing: true }), "Hallo. Und du")
  })
})

describe("joinDictation", () => {
  it("adds a space only where one is missing", () => {
    assert.equal(joinDictation("", "Hallo"), "Hallo")
    assert.equal(joinDictation("Hallo", "Welt"), " Welt")
    assert.equal(joinDictation("Hallo ", "Welt"), "Welt")
  })
})
