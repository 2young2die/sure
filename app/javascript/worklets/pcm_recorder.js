// Hands the microphone's raw samples to the page, about ten times a second.
class PcmRecorder extends AudioWorkletProcessor {
  constructor() {
    super();
    this.buffer = new Float32Array(4096);
    this.length = 0;
    this.port.onmessage = () => {
      this.send();
      this.port.postMessage(null); // everything recorded has been handed over
    };
  }

  process([input]) {
    const samples = input[0];
    if (!samples) return true;
    if (this.length + samples.length > this.buffer.length) this.send();
    this.buffer.set(samples, this.length);
    this.length += samples.length;
    return true;
  }

  send() {
    if (this.length > 0) this.port.postMessage(this.buffer.slice(0, this.length));
    this.length = 0;
  }
}

registerProcessor("pcm-recorder", PcmRecorder);
