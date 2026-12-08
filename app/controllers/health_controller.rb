# Deep health check for the load balancer / uptime monitor: database, Redis
# and the critical queue's latency. /up (Rails default) only says "the
# process is alive"; /health says "it can actually do its job".
class HealthController < ActionController::API
  CRITICAL_LATENCY_LIMIT = 30 # seconds

  def show
    checks = {
      database: check { ActiveRecord::Base.connection.select_value("SELECT 1") == 1 },
      redis: check { Infra::RedisPool.with { |r| r.ping == "PONG" } },
      critical_queue: check { Sidekiq::Queue.new("critical").latency < CRITICAL_LATENCY_LIMIT }
    }
    healthy = checks.values.all? { |c| c[:ok] }
    render json: { status: healthy ? "ok" : "degraded", checks: }, status: healthy ? :ok : :service_unavailable
  end

  private

  def check
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ok = yield
    { ok: ok ? true : false, ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1) }
  rescue StandardError => e
    { ok: false, error: e.class.name }
  end
end
