class ExpensesController < ApplicationController
  before_action :set_expense, only: [ :show, :destroy ]

  def index
    @expenses = current_user.expenses.recent_first
    @expenses = @expenses.where(status: params[:status]) if Expense.statuses.key?(params[:status])
  end

  def show
  end

  def new
    @expense = current_user.expenses.build
  end

  def create
    @expense = current_user.expenses.build(expense_params)

    if @expense.save
      redirect_to expenses_path, notice: "Expense added successfully."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    if @expense.in_mercury?
      return redirect_to expense_path(@expense), alert: "This expense already exists in Mercury and can't be deleted here."
    end

    @expense.destroy
    redirect_to expenses_path, notice: "Expense deleted."
  end

  # GET /expenses/import_csv — show CSV upload form
  def import_csv
  end

  # POST /expenses/import_csv — process CSV file upload
  def process_csv
    unless params[:csv_file].present?
      flash.now[:alert] = "Please select a CSV file to upload."
      return render :import_csv, status: :unprocessable_entity
    end

    already_reimbursed = params[:already_reimbursed] != "0"
    result = CsvImportService.new(current_user, params[:csv_file].read, already_reimbursed: already_reimbursed).import

    if result.success
      redirect_to expenses_path,
        notice: "CSV imported: #{result.imported} expenses added, #{result.skipped} skipped."
    else
      flash.now[:alert] = result.errors.join("; ")
      render :import_csv, status: :unprocessable_entity
    end
  end

  private

  def set_expense
    @expense = current_user.expenses.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to expenses_path, alert: "Expense not found."
  end

  def expense_params
    params.require(:expense).permit(
      :merchant, :amount, :currency, :expense_date,
      :category, :description, :receipt_url, :reimbursed_externally
    )
  end
end
