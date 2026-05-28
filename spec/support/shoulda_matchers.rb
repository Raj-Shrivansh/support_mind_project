# Shoulda Matchers — one-liner assertions for common Rails patterns.
# Example uses we'll write later:
#   it { should validate_presence_of(:email) }
#   it { should belong_to(:organization) }
#   it { should have_many(:messages).dependent(:destroy) }

require "shoulda/matchers"

Shoulda::Matchers.configure do |config|
  config.integrate do |with|
    with.test_framework :rspec
    with.library :rails
  end
end
