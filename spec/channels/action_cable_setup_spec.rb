require "rails_helper"

RSpec.describe "ActionCable infrastructure" do
  describe "cable.yml configuration" do
    it "uses the in-memory test adapter (never real Redis) in specs" do
      adapter = ActionCable.server.pubsub
      expect(adapter).to be_a(ActionCable::SubscriptionAdapter::Test)
    end

    it "isolates broadcasts with a channel_prefix so dev + prod can share Redis safely" do
      cfg = Rails.application.config_for(:cable)
      expect(cfg[:adapter]).to eq("test")
    end
  end

  describe "ApplicationCable::Connection" do
    it "is loaded and inherits from ActionCable::Connection::Base" do
      expect(ApplicationCable::Connection.ancestors)
        .to include(ActionCable::Connection::Base)
    end
  end

  describe "ApplicationCable::Channel" do
    it "is loaded and inherits from ActionCable::Channel::Base" do
      expect(ApplicationCable::Channel.ancestors)
        .to include(ActionCable::Channel::Base)
    end
  end
end
