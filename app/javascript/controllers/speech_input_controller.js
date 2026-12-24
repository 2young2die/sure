import { Controller } from "@hotwired/stimulus";
import { DictationDraft, SteadyPreview } from "utils/dictation_draft";
import { Resampler, SpeechSplitter, encodeWav, speechLevel } from "utils/speech_audio";

// Seconds of speech before the first preview: less is often misheard.
const PREVIEW_AFTER = 0.5;
const PREVIEW_INTERVAL = 500;
const PREVIEW_RETRY = 5000;

// Dictates into the chat box. The recording is cut at the speaker's pauses and each piece is
// transcribed on the server. While a piece is being spoken, what there is of it is transcribed over
// and over as a preview, so the text grows along in the box, where it stays editable. Nothing is
// sent as a message until they send it.
export default class extends Controller {
  static targets = ["input", "start", "stop", "status", "meter", "bar", "time"];
  static values = {
    url: String,
    workletUrl: String,
    messages: Object,
    maxSeconds: { type: Number, default: 180 },
  };

  disconnect() {
    this.cancel();
  }

  async start() {
    if (this.session) return;
    if (!navigator.mediaDevices?.getUserMedia || !window.AudioWorkletNode) return this.#fail("unsupported");

    const session = {
      requests: new AbortController(),
      queue: Promise.resolve(),
      waiting: 0, // pieces whose final text is still to come
      draft: new DictationDraft(),
      steady: new SteadyPreview(),
      preview: null, // the preview request under way
      previewed: null, // the speech it covers
      previewAt: 0, // when the next one may start
      heard: false,
    };
    this.session = session;
    this.#show("starting");
    this.#toggle(true);

    try {
      await this.#openMicrophone(session);
    } catch (error) {
      this.#release(session);
      if (this.session !== session) return;
      this.session = null;
      this.#toggle(false);
      return this.#fail(this.#microphoneProblem(error));
    }
    // Cancelled while the browser asked for permission.
    if (this.session !== session) return this.#release(session);

    session.startedAt = Date.now();
    this.#show("recording");
    this.#tick();
    session.timer = setInterval(() => this.#tick(), 250);
  }

  stop() {
    return this.#finish();
  }

  // Sending the message, or leaving the page, ends the dictation without waiting for more text.
  cancel() {
    const session = this.session;
    if (!session) return;

    this.session = null;
    session.requests.abort();
    this.#release(session);
    this.#toggle(false);
    this.#show(null);
  }

  // The person edited the box.
  edited() {
    this.session?.draft.sync(this.inputTarget.value);
  }

  async #openMicrophone(session) {
    // Created before anything is awaited: iOS only starts audio inside the click.
    session.context = new AudioContext();
    session.stream = await navigator.mediaDevices.getUserMedia({
      audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true },
    });
    await session.context.audioWorklet.addModule(this.workletUrlValue);
    await session.context.resume();

    const resampler = new Resampler(session.context.sampleRate);
    session.splitter = new SpeechSplitter((piece) => this.#transcribe(session, piece));
    session.recorder = new AudioWorkletNode(session.context, "pcm-recorder", { numberOfOutputs: 0, channelCount: 1, channelCountMode: "explicit" });
    session.recorder.port.onmessage = ({ data }) => {
      if (!data) return session.drained?.();
      session.splitter.push(resampler.push(data));
      if (this.session !== session || session.finishing) return;
      this.#draw(speechLevel(data));
      this.#preview(session);
    };
    session.context.createMediaStreamSource(session.stream).connect(session.recorder);
    // The microphone was unplugged or its permission withdrawn.
    session.stream.getAudioTracks()[0].addEventListener("ended", () => {
      if (this.session === session) this.#finish();
    });
  }

  async #finish(notice = null) {
    const session = this.session;
    if (!session || session.finishing) return;
    if (!session.startedAt) return this.cancel();

    session.finishing = true;
    clearInterval(session.timer);
    this.#toggle(false);
    if (this.hasStartTarget) this.startTarget.disabled = true;
    this.#show("transcribing");

    await new Promise((resolve) => {
      session.drained = resolve;
      session.recorder.port.postMessage("flush");
      setTimeout(resolve, 500);
    });
    this.#release(session);
    session.splitter.finish();
    await session.queue;
    if (this.session !== session) return;

    this.session = null;
    this.#toggle(false);
    if (session.heard) this.#show(notice);
    else this.#fail("nothing_heard");
  }

  // One piece at a time, so the text arrives in the order it was spoken.
  #transcribe(session, piece) {
    session.preview?.abort();
    session.preview = null;
    session.previewed = null;
    session.steady.clear();
    session.waiting += 1;
    session.queue = session.queue.then(async () => {
      if (this.session !== session) return;

      try {
        const text = await this.#request(piece, session.requests.signal);
        if (this.session !== session) return;
        if (text) session.heard = true;
        this.#write(session.draft.settle(this.inputTarget.value, text));
        session.waiting -= 1;
      } catch {
        if (this.session !== session) return;
        this.cancel();
        this.#fail("failed");
      }
    });
  }

  // Shows what has been said of the current piece so far. One request at a time, spaced by how long
  // the server takes. A preview that fails is only skipped: the piece's final text still comes.
  async #preview(session) {
    const { spoken, pausing } = session.splitter;
    const covers = `${spoken} ${pausing}`;
    if (session.preview || session.waiting > 0 || session.draft.taken || Date.now() < session.previewAt) return;
    if (spoken < PREVIEW_AFTER || covers === session.previewed) return;

    const request = new AbortController();
    const startedAt = Date.now();
    session.preview = request;
    session.previewed = covers;

    try {
      const text = await this.#request(session.splitter.current, AbortSignal.any([request.signal, session.requests.signal]));
      if (this.session !== session || session.preview !== request) return;
      if (text) {
        session.heard = true;
        const shown = session.steady.next(text, { pausing });
        if (shown) this.#write(session.draft.preview(this.inputTarget.value, shown));
      }
      session.previewAt = startedAt + Math.max(PREVIEW_INTERVAL, 1.5 * (Date.now() - startedAt), spoken * 80);
    } catch {
      if (session.preview === request) session.previewAt = Date.now() + PREVIEW_RETRY;
    } finally {
      if (session.preview === request) session.preview = null;
    }
  }

  async #request(piece, signal) {
    const body = new FormData();
    body.append("audio", new Blob([encodeWav(piece)], { type: "audio/wav" }), "speech.wav");

    const response = await fetch(this.urlValue, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "",
        Accept: "application/json",
      },
      body,
      signal,
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return (await response.json()).text;
  }

  // Keeps the cursor and selection where they are, or at the end when they were there.
  #write(edit) {
    if (!edit) return;
    const input = this.inputTarget;
    const { selectionStart, selectionEnd, selectionDirection } = input;
    const newEnd = edit.start + edit.text.length;
    const moved = (position) => {
      if (position >= edit.end) return position + newEnd - edit.end;
      return Math.min(position, Math.max(edit.start, newEnd));
    };
    const cursorAtEnd = selectionEnd === input.value.length;

    input.setRangeText(edit.text, edit.start, edit.end);
    input.setSelectionRange(moved(selectionStart), moved(selectionEnd), selectionDirection);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    if (cursorAtEnd) input.scrollTop = input.scrollHeight;
  }

  // The latest level comes in on the right and the others move along.
  #draw(level) {
    const bars = this.barTargets;
    bars.forEach((bar, index) => {
      const height = index === bars.length - 1 ? `${Math.round(15 + level * 85)}%` : bars[index + 1].style.height;
      bar.style.height = height;
    });
  }

  #tick() {
    const seconds = Math.floor((Date.now() - this.session.startedAt) / 1000);
    if (seconds >= this.maxSecondsValue) return this.#finish("limit");

    const clock = (value) => `${Math.floor(value / 60)}:${String(value % 60).padStart(2, "0")}`;
    // Changes the text node in place: replacing it would make the chat scroll to its end.
    if (this.hasTimeTarget) this.timeTarget.firstChild.data = `${clock(seconds)} / ${clock(this.maxSecondsValue)}`;
  }

  #release(session) {
    clearInterval(session.timer);
    session.stream?.getTracks().forEach((track) => track.stop());
    if (session.context && session.context.state !== "closed") session.context.close();
  }

  #toggle(recording) {
    if (!this.hasStartTarget) return;
    this.startTarget.hidden = recording;
    this.startTarget.disabled = false;
    this.stopTarget.hidden = !recording;
    this.meterTarget.hidden = !recording;
    if (!recording) for (const bar of this.barTargets) bar.style.height = "";
  }

  #microphoneProblem(error) {
    if (error.name === "NotAllowedError") return "denied";
    if (error.name === "NotFoundError" || error.name === "NotReadableError") return "no_microphone";
    return "failed";
  }

  #fail(key) {
    this.#show(key, true);
  }

  #show(key, problem = false) {
    if (!this.hasStatusTarget) return;
    this.statusTarget.textContent = key ? this.messagesValue[key] : "";
    this.statusTarget.hidden = !key;
    this.statusTarget.classList.toggle("text-destructive", problem);
    this.statusTarget.classList.toggle("text-secondary", !problem);
  }
}
