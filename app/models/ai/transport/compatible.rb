# The OpenAI API, whoever runs it: OpenAI, Gemini's compatible API, OpenRouter,
# LiteLLM, llama.cpp, Ollama, vLLM, LM Studio, embedding servers and the external assistant.
class Ai::Transport::Compatible < Ai::Transport::Base
  include Ai::Transport::RubyLlmAdapter

  private
    def run_probe(model, check, timeout:)
      case check
      when :models then probe_models(model, timeout:)
      when :chat then probe_chat(model, timeout:)
      when :tools then probe_tools(model, timeout:)
      when :embedding then probe_embedding(model, timeout:)
      end
    end

    # Model listing stays on ruby-openai, built by Ai::Transport::Http: RubyLLM 2.1.1 has no
    # public per-context model listing (Provider#list_models is :nodoc:).
    def probe_models(model, timeout:)
      response = mapping_errors { Ai::Transport::Http.openai_client(endpoint, timeout:).models.list }
      raise Ai::Error::InvalidOutput, "the models list has no data" unless response.is_a?(Hash) && response["data"].is_a?(Array)
      raise Ai::Error::InvalidOutput, "the models list has entries that aren't objects" unless response["data"].all?(Hash)

      ids = response["data"].filter_map { _1["id"] }
      # Ollama lists `llama3` as `llama3:latest`.
      unless ids.include?(model.name) || ids.include?("#{model.name}:latest")
        raise Ai::Error::ModelMissing, "#{model.name} isn't listed"
      end

      model.name
    end

    # One vector per text, with the model's dimensions. RubyLLM 2.1.1 doesn't check the row
    # count itself (2.2 does, RubyLLM #1297).
    # RubyLLM 2.1.1's embed takes no headers (crmne/ruby_llm#1556), so an endpoint that needs
    # them is refused rather than probed without them.
    def probe_embedding(model, timeout:)
      if Ai::Transport::Http.headers(endpoint).any?
        raise Ai::Error::Refused, "embedding requests can't carry the endpoint's static headers yet"
      end

      embedding = mapping_errors do
        ruby_llm_context(timeout:).embed(Ai::Transport::Base::PROBE_EMBEDDING_INPUT, model: model.name, provider: ruby_llm_provider,
                                                                       assume_model_exists: true)
      end
      vectors = embedding.vectors
      vectors = [ vectors ] if vectors.first.is_a?(Numeric)
      raise Ai::Error::InvalidOutput, "expected 1 vector, got #{vectors.size}" unless vectors.size == 1
      unless vectors.first.is_a?(Array) && vectors.first.all? { _1.is_a?(Numeric) && _1.finite? }
        raise Ai::Error::InvalidOutput, "the embedding has components that aren't finite numbers"
      end

      dimensions = vectors.first.size
      expected = model.embedding_dimensions
      raise Ai::Error::InvalidOutput, "expected #{expected} dimensions, got #{dimensions}" if expected && dimensions != expected

      dimensions
    end

    # Sent directly, as no usage tokens come back and servers differ in the optional parameters
    # they refuse: only the file, the model and the language go out.
    def run_transcribe(model, audio:, language:, timeout:)
      url = "#{ruby_llm_api_base}/audio/transcriptions"
      connection = Ai::Transport::Http.faraday(url, timeout:)
      connection.request :multipart

      mapping_errors do
        response = connection.post(url) do |request|
          request.headers.update(Ai::Transport::Http.headers(endpoint))
          request.headers["Authorization"] = "Bearer #{endpoint.api_key}" if endpoint.api_key
          request.headers["Content-Type"] = "multipart/form-data"
          request.body = {
            model: model.name, language:, file: Faraday::Multipart::FilePart.new(StringIO.new(audio), "audio/wav", "speech.wav")
          }.compact
        end
        body = response.body.to_s.dup.force_encoding(Encoding::UTF_8).scrub
        raise Ai::Error.from_status(response.status, "HTTP #{response.status}: #{body.truncate(300)}", body:) unless response.success?

        transcript(body)
      end
    end

    def transcript(body)
      parsed = JSON.parse(body)
      text = parsed["text"] if parsed.is_a?(Hash)
      raise Ai::Error::InvalidOutput, "the transcription has no text" unless text.is_a?(String)

      text.strip
    rescue JSON::ParserError
      raise Ai::Error::InvalidOutput, "the transcription isn't JSON"
    end

    # OpenRouter keeps its own RubyLLM provider: only it round-trips reasoning_details
    # (Gemini's thought signatures). Every other compatible server is :openai.
    def ruby_llm_provider = endpoint.preset == :openrouter ? :openrouter : :openai

    # Always explicit: RubyLLM's :openai provider defaults to the Responses API, a bare 404 on
    # other compatible servers.
    def ruby_llm_protocol = endpoint.responses_api ? :responses : :chat_completions

    # An OpenRouter endpoint without a URL is OpenRouter's, as for ruby-openai's client.
    def ruby_llm_api_base
      return endpoint.base_url.chomp("/") if endpoint.exact_base_url && endpoint.base_url

      base = endpoint.base_url.presence || (Ai::Transport::Http::OPENROUTER_BASE if ruby_llm_provider == :openrouter)
      Ai::Transport::Http.compatible_base(base)
    end

    def configure_provider(config)
      config.openai_use_system_role = true   # both providers read it; otherwise system prompts go as "developer"
      if ruby_llm_provider == :openrouter
        config.openrouter_api_key = endpoint.api_key
        config.openrouter_api_base = ruby_llm_api_base if endpoint.base_url.present?
        config.openrouter_app_name = OPENROUTER_APP_NAME   # RubyLLM otherwise sends "RubyLLM"
        config.openrouter_app_url = OPENROUTER_APP_URL
      else
        config.openai_api_key = endpoint.api_key.presence || "none"   # RubyLLM requires one; local servers ignore it
        config.openai_api_base = ruby_llm_api_base
      end
    end
end
