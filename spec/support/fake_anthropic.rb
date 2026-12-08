# Scripted stand-in for Anthropic::Client: returns canned responses in order
# and records every request, so the assistant can be tested
# deterministically, offline, and without spending tokens.
class FakeAnthropic
  Block = Struct.new(:type, :text, keyword_init: true)
  Usage = Struct.new(:input_tokens, :output_tokens)
  Response = Struct.new(:content, :stop_reason, :usage)

  attr_reader :requests

  def initialize(*responses)
    @responses = responses
    @requests = []
  end

  def beta = self
  def messages = self

  def create(**params)
    @requests << params.deep_dup
    response = @responses.shift || raise("FakeAnthropic: no scripted response left")
    raise response if response.is_a?(Exception)

    response
  end

  def self.json(answer, stop_reason: :end_turn)
    Response.new([ Block.new(type: :text, text: JSON.generate(answer)) ], stop_reason, Usage.new(900, 80))
  end

  def self.text(text, stop_reason: :end_turn)
    Response.new([ Block.new(type: :text, text:) ], stop_reason, Usage.new(900, 80))
  end

  def self.refusal = Response.new([], :refusal, Usage.new(900, 0))
end
