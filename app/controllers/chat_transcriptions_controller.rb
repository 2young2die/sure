# Turns one piece of a dictated chat message into text. The browser sends pieces while the person
# is still speaking, so the text grows in the message box. The recording is passed on and forgotten.
class ChatTranscriptionsController < ApplicationController
  include AiFeatureGuard

  # The browser cuts pieces at 30 seconds, which is 960 KB of 16 kHz mono WAV.
  MAX_AUDIO_BYTES = 2.megabytes

  requires_ai :transcribe

  def create
    audio = wav_upload
    return render json: { error: "invalid_audio" }, status: :unprocessable_entity unless audio

    model = Ai.plan(:transcribe, family: Current.family, user: Current.user).model
    text = Ai::Transport.for(model.endpoint).transcribe(model, audio:, language: spoken_language, family: Current.family)
    render json: { text: }
  rescue Ai::Error::Base
    # Recorded for the operator by Ai::Instrumentation::DebugLogSubscriber.
    render json: { error: "transcription_failed" }, status: :bad_gateway
  end

  private
    def wav_upload
      file = params[:audio]
      return unless file.is_a?(ActionDispatch::Http::UploadedFile) && file.size <= MAX_AUDIO_BYTES

      audio = file.read
      audio if audio.byteslice(0, 4) == "RIFF" && audio.byteslice(8, 4) == "WAVE"
    end

    # A piece can be one short word, too little to detect a language from.
    def spoken_language = I18n.locale.to_s.split("-").first
end
