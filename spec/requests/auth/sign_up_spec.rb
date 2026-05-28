require "rails_helper"

RSpec.describe "POST /users (signup)", type: :request do
  let(:valid_params) do
    {
      user: {
        name: "Alice Owner",
        email: "alice@acme.test",
        password: "password123",
        password_confirmation: "password123",
        organization_attributes: { name: "Acme Corp", slug: "acme" }
      }
    }
  end

  describe "with valid params" do
    it "creates exactly one Organization and one User atomically" do
      expect {
        post user_registration_path, params: valid_params
      }.to change(Organization, :count).by(1)
       .and change(User, :count).by(1)
    end

    it "assigns the new user as the org_admin of the new organization" do
      post user_registration_path, params: valid_params
      user = User.find_by(email: "alice@acme.test")
      expect(user.role).to eq("org_admin")
      expect(user.organization.slug).to eq("acme")
    end

    it "redirects to the authenticated root" do
      post user_registration_path, params: valid_params
      expect(response).to redirect_to(authenticated_root_path)
    end
  end

  describe "atomicity guarantee" do
    it "rolls back the Organization if User creation fails" do
      bad_params = valid_params.deep_dup
      bad_params[:user][:email] = "not-an-email"  # fails User validation

      expect {
        post user_registration_path, params: bad_params
      }.not_to change(Organization, :count)

      expect(User.count).to eq(0)
    end

    it "rolls back the User if Organization creation fails" do
      bad_params = valid_params.deep_dup
      bad_params[:user][:organization_attributes][:slug] = "Bad Slug!"  # invalid format

      expect {
        post user_registration_path, params: bad_params
      }.not_to change(User, :count)

      expect(Organization.count).to eq(0)
    end

    it "rolls back both when a duplicate slug is submitted" do
      create(:organization, slug: "acme")

      # `change.by(0)` is the chainable equivalent of `not_change`. The
      # `not_change` matcher exists in some codebases via
      # `define_negated_matcher`, but `change.by(0)` is built in and reads
      # just as well.
      expect {
        post user_registration_path, params: valid_params
      }.to change(Organization, :count).by(0)
       .and change(User, :count).by(0)
    end
  end

  describe "error rendering" do
    it "surfaces organization errors on the form" do
      bad_params = valid_params.deep_dup
      bad_params[:user][:organization_attributes][:slug] = "X"  # too short

      post user_registration_path, params: bad_params
      expect(response.body).to include("Organization")
    end
  end
end
