require "test_helper"

class ChatTranscriptionsControllerTest < ActionDispatch::IntegrationTest
  SPEECH_URL = "http://gpu.local:8080/v1/audio/transcriptions".freeze
  WAV = "RIFF\x24\x00\x00\x00WAVEfmt sound".b.freeze

  setup do
    sign_in @user = users(:family_admin)
    use_ai_routes
  end

  test "returns the spoken text, asking in the user's language" do
    @user.update!(locale: "de")
    request = stub_request(:post, SPEECH_URL).with { _1.body.b.match?(/name="language"\r\n(?:.+\r\n)*\r\nde\r\n/) }
                                            .to_return(status: 200, body: { text: "Hallo" }.to_json)

    dictate WAV

    assert_response :success
    assert_equal({ "text" => "Hallo" }, response.parsed_body)
    assert_requested request
  end

  test "silence is an empty text, not an error" do
    stub_request(:post, SPEECH_URL).to_return(status: 200, body: { text: "" }.to_json)

    dictate WAV

    assert_response :success
    assert_equal "", response.parsed_body["text"]
  end

  test "a failing speech server is a bad gateway without its message, and is logged" do
    stub_request(:post, SPEECH_URL).to_return(status: 500, body: "internal details")

    assert_difference -> { DebugLogEntry.where(category: "ai").count } do
      dictate WAV
    end

    assert_response :bad_gateway
    assert_not_includes response.body, "internal details"
  end

  test "refuses anything that isn't a short WAV recording" do
    dictate "OggS not a wav"
    assert_response :unprocessable_entity

    dictate WAV + ("x" * ChatTranscriptionsController::MAX_AUDIO_BYTES)
    assert_response :unprocessable_entity

    post chat_transcription_url, params: { audio: "text" }, headers: { Accept: "application/json" }
    assert_response :unprocessable_entity
    assert_not_requested :post, SPEECH_URL
  end

  test "forbidden without AI consent, and without a speech model" do
    @user.update!(ai_enabled: false)
    dictate WAV
    assert_response :forbidden

    @user.update!(ai_enabled: true)
    use_ai_routes(transcribe: [])
    dictate WAV
    assert_response :forbidden
  end

  test "the chat box shows the microphone only with a speech model" do
    get new_chat_url
    assert_select "#chat-form[data-controller~=speech-input] button[data-action='speech-input#start']"
    assert_select "#chat-form button[disabled][title]", count: 0

    use_ai_routes(transcribe: [])
    get new_chat_url
    assert_select "#chat-form textarea"
    assert_select "[data-action='speech-input#start']", count: 0
  end

  private
    def dictate(bytes)
      file = Tempfile.new([ "speech", ".wav" ], binmode: true)
      file.write(bytes)
      file.rewind
      post chat_transcription_url, params: { audio: Rack::Test::UploadedFile.new(file, "audio/wav") }, headers: { Accept: "application/json" }
    end
end
