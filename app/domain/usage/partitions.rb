module Usage
  # Monthly partitions of usage_events, created ahead of time. Creating a
  # partition for a range that already has rows in the DEFAULT partition
  # fails, so they are created months in advance (and ingestion refuses
  # events from the future).
  module Partitions
    module_function

    # @return [Array<String>] names of the partitions created
    def ensure_ahead!(from: Date.current, months: 3)
      (0..months).filter_map do |offset|
        month = (from >> offset).beginning_of_month
        name = "usage_events_#{month.strftime('%Y_%m')}"
        next if exists?(name)

        connection = ActiveRecord::Base.connection
        connection.execute(<<~SQL)
          CREATE TABLE IF NOT EXISTS #{connection.quote_table_name(name)} PARTITION OF usage_events
            FOR VALUES FROM (#{connection.quote(month.iso8601)}) TO (#{connection.quote(month.next_month.iso8601)})
        SQL
        name
      end
    end

    def exists?(name) = ActiveRecord::Base.connection.table_exists?(name)

    def list
      ActiveRecord::Base.connection.select_values(<<~SQL)
        SELECT c.relname FROM pg_inherits i
        JOIN pg_class c ON c.oid = i.inhrelid
        JOIN pg_class p ON p.oid = i.inhparent
        WHERE p.relname = 'usage_events' ORDER BY c.relname
      SQL
    end
  end
end
