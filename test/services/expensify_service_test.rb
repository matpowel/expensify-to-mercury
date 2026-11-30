require "test_helper"

class ExpensifyServiceTest < ActiveSupport::TestCase
  EXPORT_CSV = <<~CSV.freeze
    TransactionID,ReportID,ReportName,ReportStatus,Merchant,AmountCents,Currency,Date,Category,Tag,Comment,Reimbursable,ReceiptURL
    "t-1","R1","March travel","Reimbursed","Delta, Inc.",45000,"USD","2024-03-04","Travel","","Flight to ""NYC""",true,"https://www.expensify.com/receipts/t1.jpg"
    "t-2","R2","April","Approved","Uber",2310,"USD","2024-04-02","Travel","Client A","",true,""
    "t-3","R3","Card","Approved","AWS",9999,"USD","2024-04-05","Software","","",false,""
  CSV

  setup do
    @stubs = Faraday::Adapter::Test::Stubs.new
    @sleeps = []
    @service = ExpensifyService.new(users(:alice), stubs: @stubs, sleeper: ->(s) { @sleeps << s })
    @jobs = []
  end

  # Stub the Integration Server endpoint with a block receiving the parsed job.
  def stub_api(&responder)
    @stubs.post("/Integration-Server/ExpensifyIntegrations") do |env|
      params = Rack::Utils.parse_query(env.body)
      job = JSON.parse(params["requestJobDescription"])
      @jobs << job.merge("_template" => params["template"])
      responder.call(job)
    end
  end

  test "date_windows splits a range into windows of at most one year" do
    windows = ExpensifyService.date_windows(Date.new(2022, 3, 15), Date.new(2024, 6, 1))
    assert_equal [
      [ Date.new(2022, 3, 15), Date.new(2023, 3, 14) ],
      [ Date.new(2023, 3, 15), Date.new(2024, 3, 14) ],
      [ Date.new(2024, 3, 15), Date.new(2024, 6, 1) ]
    ], windows
  end

  test "fetch_expenses returns error when credentials missing" do
    result = ExpensifyService.new(users(:bob)).fetch_expenses(start_date: Date.new(2024, 1, 1))
    assert_not result.success
    assert_match(/not configured/, result.error)
  end

  test "fetch_expenses runs a file job then a download job per window" do
    stub_api do |job|
      case job["type"]
      when "file" then [ 200, {}, "expensify_to_mercury_abc.csv" ]
      when "download" then [ 200, {}, EXPORT_CSV ]
      end
    end

    windows = []
    result = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 6, 30)) do |from, to, count|
      windows << [ from, to, count ]
    end

    assert result.success, result.error
    assert_equal [ [ Date.new(2024, 1, 1), Date.new(2024, 6, 30), 3 ] ], windows

    file_job, download_job = @jobs
    assert_equal "file", file_job["type"]
    assert_equal "combinedReportData", file_job.dig("inputSettings", "type")
    assert_equal "OPEN,SUBMITTED,APPROVED,REIMBURSED,ARCHIVED", file_job.dig("inputSettings", "reportState")
    assert_equal({ "startDate" => "2024-01-01", "endDate" => "2024-06-30" }, file_job.dig("inputSettings", "filters"))
    assert_equal({ "partnerUserID" => "partner_alice", "partnerUserSecret" => "secret_alice" }, file_job["credentials"])
    assert_not file_job.key?("onFinish"), "must not mark reports as exported"
    assert_includes file_job["_template"], "report.transactionList"

    assert_equal "download", download_job["type"]
    assert_equal "expensify_to_mercury_abc.csv", download_job["fileName"]
    assert_equal "integrationServer", download_job["fileSystem"]
  end

  test "parses the export into expense attributes" do
    stub_api { |job| job["type"] == "file" ? [ 200, {}, "f.csv" ] : [ 200, {}, EXPORT_CSV ] }

    expenses = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 6, 30)).data.index_by { |e| e[:expensify_transaction_id] }

    flight = expenses["t-1"]
    assert_equal "Delta, Inc.", flight[:merchant]
    assert_equal 45000, flight[:amount_cents]
    assert_equal Date.new(2024, 3, 4), flight[:expense_date]
    assert_equal "R1", flight[:expensify_report_id]
    assert_equal "Reimbursed", flight[:expensify_report_status]
    assert_equal "https://www.expensify.com/receipts/t1.jpg", flight[:receipt_url]
    assert_includes flight[:description], 'Flight to "NYC"'
    assert flight[:reimbursed_externally]

    uber = expenses["t-2"]
    assert uber[:reimbursable]
    assert_not uber[:reimbursed_externally], "Approved-but-unpaid reports are not settled"
    assert_includes uber[:description], "Tag: Client A"

    aws = expenses["t-3"]
    assert_not aws[:reimbursable]
    assert aws[:reimbursed_externally], "company-paid expenses never need a payout"
  end

  test "splits long histories into yearly windows and throttles requests" do
    stub_api { |job| job["type"] == "file" ? [ 200, {}, "f.csv" ] : [ 200, {}, EXPORT_CSV ] }

    result = @service.fetch_expenses(start_date: Date.new(2021, 1, 1), end_date: Date.new(2023, 12, 31))

    assert result.success
    assert_equal 6, @jobs.size # 3 windows x (file + download)
    starts = @jobs.select { |j| j["type"] == "file" }.map { |j| j.dig("inputSettings", "filters", "startDate") }
    assert_equal %w[2021-01-01 2022-01-01 2023-01-01], starts
    assert_equal 3, result.data.size, "duplicates across windows are merged"
    assert @sleeps.all? { |s| s <= ExpensifyService::MIN_REQUEST_INTERVAL }
    assert_operator @sleeps.size, :>=, 5
  end

  test "treats a 'no reports' response as an empty window" do
    stub_api { [ 200, {}, { responseCode: 410, responseMessage: "No Reports found" }.to_json ] }

    result = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 2, 1))
    assert result.success
    assert_empty result.data
  end

  test "surfaces Expensify API errors" do
    stub_api { [ 200, {}, { responseCode: 407, responseMessage: "Authentication error" }.to_json ] }

    result = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 2, 1))
    assert_not result.success
    assert_match(/407: Authentication error/, result.error)
  end

  test "surfaces HTTP errors" do
    stub_api { [ 503, {}, "unavailable" ] }

    result = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 2, 1))
    assert_not result.success
    assert_match(/HTTP error 503/, result.error)
  end

  test "backs off and retries when rate limited" do
    calls = 0
    stub_api do |job|
      calls += 1
      next [ 429, {}, "slow down" ] if calls == 1
      job["type"] == "file" ? [ 200, {}, "f.csv" ] : [ 200, {}, EXPORT_CSV ]
    end

    result = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 2, 1))
    assert result.success, result.error
    assert_includes @sleeps, ExpensifyService::RATE_LIMIT_BACKOFF
  end

  test "accepts a JSON file job response" do
    stub_api { |job| job["type"] == "file" ? [ 200, {}, { fileName: "x.csv", responseCode: 200 }.to_json ] : [ 200, {}, EXPORT_CSV ] }

    result = @service.fetch_expenses(start_date: Date.new(2024, 1, 1), end_date: Date.new(2024, 2, 1))
    assert result.success
    assert_equal "x.csv", @jobs.last["fileName"]
  end

  test "parse_export skips repeated header lines and rows without dates" do
    csv = EXPORT_CSV + "TransactionID,ReportID,ReportName,ReportStatus,Merchant,AmountCents,Currency,Date,Category,Tag,Comment,Reimbursable,ReceiptURL\n" \
                       "\"t-9\",\"R9\",\"\",\"Open\",\"X\",100,\"USD\",\"\",\"\",\"\",\"\",true,\"\"\n"
    rows = ExpensifyService.parse_export(csv)
    assert_equal %w[t-1 t-2 t-3], rows.map { |r| r[:expensify_transaction_id] }
  end

  test "verify_credentials uses the policy list" do
    stub_api { [ 200, {}, { policyList: [ { id: "P1" }, { id: "P2" } ], responseCode: 200 }.to_json ] }

    result = @service.verify_credentials
    assert result.success
    assert_equal 2, result.data[:policy_count]
    assert_equal "policyList", @jobs.first.dig("inputSettings", "type")
  end

  test "verify_credentials reports invalid credentials" do
    stub_api { [ 200, {}, { responseCode: 407, responseMessage: "Incorrect credentials" }.to_json ] }

    result = @service.verify_credentials
    assert_not result.success
    assert_match(/Incorrect credentials/, result.error)
  end
end
