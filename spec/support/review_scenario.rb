# frozen_string_literal: true

# One deterministic provider script shared by the Lite and AMQP checks.
module PlexusReviewScenario
  module_function

  QUESTIONS = {
    'garden-a' => 'The timer reads 12 minutes. Should we enforce the ten-minute cutoff?',
    'timer-a'  => 'Does 12 exceed 10?'
  }.freeze
  TOOL = Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME

  def pair(prefix:, **)
    %w[a b].map do |suffix|
      id = "#{prefix}-#{suffix}"
      { id: id, provider: :offline, instance: id, model: id }
    end
  end

  def scripted_reply(model:, messages:, tools:, fleet:, **)
    question = QUESTIONS[model]
    if question && messages.last.role != :tool && !messages.last.content.include?('Private review evidence')
      raise 'Missing native review tool.' unless tools.key?(TOOL.to_sym)

      arguments = { question: question }
      arguments[:fleet] = true if fleet && model == 'garden-a'
      call = Legion::Extensions::Llm::Canonical::ToolCall.build(name: TOOL, arguments: arguments)
    end

    Legion::Extensions::Llm::Canonical::Response.build(
      model: model, text: call ? '' : scripted_text(model: model),
      tool_calls: [call].compact, stop_reason: call ? :tool_use : :end_turn
    )
  end

  def scripted_text(model:, **)
    case model
    when 'garden-a' then 'Stop the sprinkler.'
    when 'garden-b' then 'I will leave the valve closed.'
    when 'timer-a', 'timer-b' then "Decision: yes\nEvidence: The cutoff applies."
    else "Decision: yes\nEvidence: Twelve exceeds ten."
    end
  end

  def publish!(inventory:, fleet: false, **)
    seats = pair(prefix: 'garden')
    reviewers = [pair(prefix: 'timer'), pair(prefix: 'math')]
    [seats, *reviewers].each_with_index do |level, index|
      level.each do |seat|
        tier = fleet && index == 1 ? :fleet : :local
        inventory.publish(**seat, tools: index < reviewers.size, tier: tier) { |**call| scripted_reply(**call, fleet: fleet) }
      end
    end
    { seed: 'Can we keep watering the rose garden?', participants: seats, max_turns: 2, reviewers: reviewers }
  end
end
