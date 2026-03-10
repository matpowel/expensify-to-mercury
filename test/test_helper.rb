ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Helper to sign in a user in controller/integration tests
    def sign_in(user)
      post login_path, params: { email: user.email, password: "password123" }
    end
  end
end

module ActionDispatch
  class IntegrationTest
    def sign_in(user)
      post login_path, params: { email: user.email, password: "password123" }
    end
  end
end
