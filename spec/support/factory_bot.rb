# Lets you write `create(:user)` instead of `FactoryBot.create(:user)`.
# Tiny syntactic win, big readability gain across thousands of specs.

RSpec.configure do |config|
  config.include FactoryBot::Syntax::Methods
end
