class ExpensesController < ApplicationController
  before_action :set_expense, only: [ :show, :destroy ]

  def index
    @expenses = current_user.expenses.recent_first
    @expenses = @expenses.where(status: params[:status]) if params[:status].present?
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

    csv_content = params[:csv_file].read.force_encoding("UTF-8")
    result = CsvImportService.new(current_user, csv_content).import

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
      :category, :description, :receipt_url
    )
  end
end
