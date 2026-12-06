module Aandelen
  class AutomatischeTransactie
    def self.execute(new_user, inviter = nil)
      return unless new_user

      # Vind de uitnodiger via Invite (tenzij al meegegeven)
      inviter ||= new_user.invited_by
      return unless inviter
      return if inviter.id == new_user.id

      transaction = nil

      ActiveRecord::Base.transaction do
        inviter.lock!
        new_user.lock!

        # Voorkom een dubbele welkomsttransactie (meerdere hooks kunnen afgaan)
        next if ::AandelenTransaction.exists?(sender_id: inviter.id, receiver_id: new_user.id)

        inviter_aandelen = inviter.aandelen_balance || 0
        helft_aandelen = (inviter_aandelen / 2).floor
        next if helft_aandelen <= 0

        inviter.update!(aandelen_balance: inviter_aandelen - helft_aandelen)
        new_user.update!(aandelen_balance: (new_user.aandelen_balance || 0) + helft_aandelen)

        transaction = ::AandelenTransaction.create!(
          sender: inviter,
          receiver: new_user,
          amount: helft_aandelen,
          description: "Welkom bij Magast! #{inviter.username} heeft zo veel vertrouwen in jou dat hij de helft van zijn aandelen schenkt als welkomstgeschenk!"
        )
      end

      return unless transaction

      # Zet de transactie ook in het transactieoverzicht (PM) van beide gebruikers
      Jobs.enqueue(
        :send_aandelen_messages,
        sender_id: inviter.id,
        receiver_id: new_user.id,
        amount: transaction.amount,
        description: transaction.description
      )
    rescue => e
      Rails.logger.error("[AANDELEN] automatische transactie failed: #{e.class}: #{e.message}\n#{e.backtrace.join("\n")}")
    end
  end
end
