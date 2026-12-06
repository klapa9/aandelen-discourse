# frozen_string_literal: true

module Aandelen
  # Beheert het privébericht "Jouw Aandelen Transactieoverzicht".
  # Het eerste bericht bevat een tabel met alle transacties (nieuwste bovenaan)
  # die telkens opnieuw opgebouwd wordt uit aandelen_transactions.
  class TransactieOverzicht
    TITLE = "Jouw Aandelen Transactieoverzicht"
    MAX_ROWS = 200
    TIME_ZONE = "Europe/Brussels"

    def self.find_or_create_pm(user)
      pm = TopicCustomField
             .where(name: "is_aandelen_log", value: "t")
             .joins(topic: :topic_users)
             .where(topics: { archetype: "private_message", user_id: Discourse.system_user.id })
             .where(topic_users: { user_id: user.id })
             .first
             &.topic

      return pm if pm

      post = PostCreator.create!(
        Discourse.system_user,
        archetype: Archetype.private_message,
        title: TITLE,
        raw: build_raw(user),
        target_usernames: user.username,
        validate: false
      )

      post.topic.custom_fields["is_aandelen_log"] = "t"
      post.topic.save!
      post.topic
    end

    # Bouwt de tabel in het eerste bericht opnieuw op.
    def self.refresh!(user)
      topic = find_or_create_pm(user)
      first_post = topic.first_post
      return unless first_post

      raw = build_raw(user)
      return if first_post.raw == raw

      first_post.revise(
        Discourse.system_user,
        { raw: raw },
        skip_validations: true,
        skip_revision: true,
        bypass_bump: true
      )
    end

    # Handig voor in de Rails-console: alle overzichten opnieuw opbouwen.
    def self.refresh_all!
      user_ids = ::AandelenTransaction.distinct.pluck(:sender_id) |
                 ::AandelenTransaction.distinct.pluck(:receiver_id)

      User.where(id: user_ids).find_each do |user|
        refresh!(user)
      rescue => e
        Rails.logger.error("[AANDELEN] refresh overzicht #{user.username} failed: #{e.class}: #{e.message}")
      end
    end

    def self.build_raw(user)
      txs = ::AandelenTransaction
              .includes(:sender, :receiver)
              .where("sender_id = ? OR receiver_id = ?", user.id, user.id)
              .order(created_at: :desc, id: :desc)
              .limit(MAX_ROWS)
              .to_a

      lines = []
      lines << "Dit is een automatisch overzicht van de aandelen die je ontvangt of verstuurt. De nieuwste transactie staat bovenaan."
      lines << ""
      lines << "**Huidig saldo: #{user.reload.aandelen_balance || 0} aandelen**"
      lines << ""

      if txs.empty?
        lines << "_Nog geen transacties._"
        return lines.join("\n")
      end

      lines << "| Datum | Type | Aantal | Wie | Omschrijving |"
      lines << "|---|---|---:|---|---|"

      txs.each do |tx|
        sent = tx.sender_id == user.id
        date = tx.created_at.in_time_zone(TIME_ZONE).strftime("%d-%m-%Y %H:%M")
        type = sent ? "Verzonden" : "Ontvangen"
        amount = sent ? "-#{tx.amount}" : "+#{tx.amount}"
        # Ontvangen aandelen blijven anoniem, net als in de pop-up.
        # Geen @-vermelding, anders krijgt de ontvanger bij elke update een melding.
        who = sent ? tx.receiver&.username.to_s : "een gentleman"

        lines << "| #{date} | #{type} | #{amount} | #{who} | #{cell(tx.description)} |"
      end

      lines.join("\n")
    end

    def self.cell(text)
      return "" if text.blank?
      text.to_s.gsub("|", "\\|").gsub(/\s*\n\s*/, " ").strip
    end
  end
end
