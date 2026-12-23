# frozen_string_literal: true

require "test_helper"
require "openssl"

# EnableBankingItem declares `credential_scope :per_connection`: a member may
# connect their own bank with the household's credentials, and manage that
# connection and no other.
class EnableBankingItemsMemberTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:family_admin)
    @member = users(:family_member)
    @family = @member.family
    @admins_item = create_item(@admin, aspsp_name: "Admins Bank", session_id: "admin_session", session_expires_at: 30.days.from_now)
    sign_in @member
  end

  test "a member is offered the household's provider" do
    get new_depository_path(step: "method_select")

    assert_response :success
    assert_select "a[href^='#{new_enable_banking_item_path}']"
  end

  test "without household credentials there is nothing for a member to connect" do
    @admins_item.destroy!

    get new_depository_path(step: "method_select")

    assert_response :success
    assert_select "a[href^='#{new_enable_banking_item_path}']", count: 0
  end

  test "the dialog lets a member add a bank without naming the admin's one" do
    get new_enable_banking_item_url

    assert_response :success
    assert_select "[href='#{new_connection_enable_banking_item_path(@admins_item)}'], form[action='#{new_connection_enable_banking_item_path(@admins_item)}']"
    assert_no_match(/Admins Bank/, response.body)
    assert_no_match(/household_app|PRIVATE KEY/, response.body)
  end

  test "a member connects their own bank and owns the connection and its accounts" do
    Provider::EnableBanking.any_instance.stubs(:get_aspsps).returns(aspsps: [ { name: "Members Bank", country: "DE" } ])
    get select_bank_enable_banking_item_url(@admins_item, new_connection: true)
    assert_response :success

    item = start_connection
    assert_equal @member, item.owner
    assert_equal @admins_item.application_id, item.application_id

    EnableBankingItem.any_instance.expects(:complete_authorization).with(code: "code")
    get callback_enable_banking_items_url, params: { code: "code", state: @state }
    assert_redirected_to accounts_path

    bank_account = item.enable_banking_accounts.create!(name: "Members Giro", uid: "eb_member", currency: "EUR")
    get setup_accounts_enable_banking_item_url(item)
    assert_response :success
    post complete_account_setup_enable_banking_item_url(item), params: { account_types: { bank_account.id => "Depository" } }

    assert_equal @member, bank_account.reload.account_provider.account.owner
  end

  test "accounts belong to the connection's owner when an admin finishes the setup" do
    item = create_item(@member)
    bank_account = item.enable_banking_accounts.create!(name: "Members Giro", uid: "eb_member", currency: "EUR")
    sign_in @admin

    post complete_account_setup_enable_banking_item_url(item), params: { account_types: { bank_account.id => "Depository" } }

    assert_equal @member, bank_account.reload.account_provider.account.owner
  end

  test "a member manages their own connection" do
    item = create_item(@member)

    post sync_enable_banking_item_url(item)
    assert_redirected_to accounts_path
    assert_nil flash[:alert]

    EnableBankingItem.any_instance.stubs(:revoke_session)
    assert_enqueued_with(job: DestroyJob) { delete enable_banking_item_url(item) }
    assert_redirected_to accounts_path
  end

  test "a member cannot touch a connection someone else owns" do
    EnableBankingItem.any_instance.expects(:sync_later).never
    EnableBankingItem.any_instance.expects(:begin_authorization!).never

    assert_no_difference -> { @family.enable_banking_items.count } do
      [
        -> { post sync_enable_banking_item_url(@admins_item) },
        -> { delete enable_banking_item_url(@admins_item) },
        -> { post reauthorize_enable_banking_item_url(@admins_item) },
        -> { get select_bank_enable_banking_item_url(@admins_item) },
        -> { post authorize_enable_banking_item_url(@admins_item), params: { aspsp_name: "Members Bank" } },
        -> { get setup_accounts_enable_banking_item_url(@admins_item) },
        -> { post complete_account_setup_enable_banking_item_url(@admins_item) }
      ].each do |request|
        request.call
        assert_redirected_to accounts_path
        assert_equal I18n.t("shared.require_connector_owner"), flash[:alert]
      end
    end
    assert_not @admins_item.reload.scheduled_for_deletion?
  end

  test "a member cannot enter or change credentials, not even on their own connection" do
    item = create_item(@member)

    patch enable_banking_item_url(item), params: { enable_banking_item: { application_id: "other_app" } }
    assert_equal I18n.t("shared.require_admin"), flash[:alert]
    assert_equal "household_app", item.reload.application_id

    assert_no_difference -> { EnableBankingItem.count } do
      post enable_banking_items_url, params: { enable_banking_item: { country_code: "DE", application_id: "x", client_certificate: "y" } }
    end
  end

  test "a member cannot link bank accounts through the admin-only actions" do
    bank_account = @admins_item.enable_banking_accounts.create!(name: "Admins Giro", uid: "eb_admin", currency: "EUR")

    assert_no_difference -> { AccountProvider.count } do
      post link_accounts_enable_banking_items_url, params: { account_uids: [ "eb_admin" ] }
      post link_existing_account_enable_banking_items_url,
           params: { account_id: accounts(:depository).id, enable_banking_account_id: bank_account.id }
    end
  end

  test "a guest may not connect a bank" do
    @member.update!(role: :guest)

    post authorize_enable_banking_item_url(@admins_item), params: { aspsp_name: "Members Bank", new_connection: "true" }

    assert_redirected_to accounts_path
    assert_equal 1, @family.enable_banking_items.count
  end

  test "another family's connection stays out of reach" do
    other = families(:empty).enable_banking_items.create!(
      name: "Other", country_code: "DE", application_id: "other", client_certificate: OpenSSL::PKey::RSA.new(2048).to_pem
    )

    post authorize_enable_banking_item_url(other), params: { aspsp_name: "Members Bank", new_connection: "true" }

    assert_response :not_found
  end

  private

    def create_item(owner, **attributes)
      @family.enable_banking_items.create!(
        name: "Enable Banking Connection", country_code: "DE", application_id: "household_app",
        client_certificate: OpenSSL::PKey::RSA.new(2048).to_pem, owner: owner, **attributes
      )
    end

    def start_connection
      EnableBankingItem.any_instance.stubs(:begin_authorization!).with do |**options|
        @state = options[:state]
      end.returns("https://auth.enablebanking.com/start")

      post authorize_enable_banking_item_url(@admins_item), params: { aspsp_name: "Members Bank", new_connection: "true" }
      assert_redirected_to "https://auth.enablebanking.com/start"
      @family.enable_banking_items.where.not(id: @admins_item.id).sole
    end
end
