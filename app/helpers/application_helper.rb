module ApplicationHelper
  # Only http(s) URLs are rendered as links (blocks javascript: and data: URLs).
  def safe_external_url(url)
    uri = URI.parse(url.to_s.strip)
    uri.to_s if uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    nil
  end

  def format_money(amount, currency)
    number_to_currency(amount, unit: currency == "USD" ? "$" : "#{currency} ", negative_format: "-%u%n")
  end

  def render_status_badge(status)
    case status.to_s
    when "pending"
      tag.span("Pending",
        style: "background:#fff3cd;color:#856404;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    when "synced"
      tag.span("✓ Synced",
        style: "background:#d4edda;color:#155724;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    when "failed"
      tag.span("✗ Failed",
        style: "background:#f8d7da;color:#721c24;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    when "skipped"
      tag.span("Skipped",
        style: "background:#e9ecef;color:#6c757d;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    else
      tag.span(status.to_s.capitalize,
        style: "background:#e9ecef;color:#6c757d;padding:2px 8px;border-radius:12px;font-size:12px;")
    end
  end

  def render_sync_status_badge(status)
    case status.to_s
    when "queued"
      tag.span("… Queued",
        style: "background:#e9ecef;color:#495057;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    when "running"
      tag.span("⟳ Running",
        style: "background:#cce5ff;color:#004085;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    when "completed"
      tag.span("✓ Completed",
        style: "background:#d4edda;color:#155724;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    when "failed"
      tag.span("✗ Failed",
        style: "background:#f8d7da;color:#721c24;padding:2px 8px;border-radius:12px;font-size:12px;white-space:nowrap;")
    else
      tag.span(status.to_s.capitalize,
        style: "background:#e9ecef;color:#6c757d;padding:2px 8px;border-radius:12px;font-size:12px;")
    end
  end
end
