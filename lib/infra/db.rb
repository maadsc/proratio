module Infra
  module Db
    module_function

    # Runs the block in a REPEATABLE READ transaction: every query sees the
    # same snapshot of the database. Isolation can only be chosen when the
    # transaction starts, so inside an already-open transaction (e.g. a
    # transactional test) the block simply joins it.
    def snapshot(&)
      if ActiveRecord::Base.connection.transaction_open?
        ActiveRecord::Base.transaction(&)
      else
        ActiveRecord::Base.transaction(isolation: :repeatable_read, &)
      end
    end
  end
end
