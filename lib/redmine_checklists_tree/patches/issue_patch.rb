require_dependency 'issue'

module RedmineChecklistsTree
  module Patches
    module IssuePatch
      def self.included(base)
        base.send(:include, InstanceMethods)
        base.class_eval do
          has_many :checklist_trees,
                   -> { order("#{ChecklistTree.table_name}.position, #{ChecklistTree.table_name}.id") },
                   class_name:  'ChecklistTree',
                   dependent:   :destroy,
                   inverse_of:  :issue

          has_one :checklist_tree_config,
                  class_name: 'ChecklistTreeConfig',
                  dependent:  :destroy

          accepts_nested_attributes_for :checklist_trees,
                                        allow_destroy: true,
                                        reject_if: proc { |a| a['subject'].blank? }

          alias_method :checklist_trees_attributes_orig=, :checklist_trees_attributes=

          def checklist_trees_attributes=(attrs)
            if attrs.is_a?(Hash)
              # 生のattrハッシュを保存（resolve_clt_tmp_parentsで使用）
              instance_variable_set(:@clt_raw_attrs, attrs)

              processed = {}
              attrs.each do |form_key, v|
                v = v.dup
                tmp_parent = v['parent_id'].to_s.start_with?('tmp_') ? v['parent_id'].to_s : nil
                # tmp_のparent_idは一時的にnilにして保存後に解決
                v['parent_id'] = nil if tmp_parent
                # 保存前にフォームを描き直すとき（ステータス変更・入力エラー）に、未保存の項目と親子を復元するためのキー
                v['clt_form_key']       = v['id'].present? ? nil : form_key.to_s
                v['clt_parent_tmp_key'] = tmp_parent
                processed[form_key] = v
              end
              self.checklist_trees_attributes_orig = processed
            else
              self.checklist_trees_attributes_orig = attrs
            end
          end

          before_save :detach_moved_clt_children

          # after_save は宣言順に動く（本体の create_journal が先）。
          # 履歴の JSON を作る前に、新規の子の parent_id を実 id にしておく
          after_save :resolve_clt_tmp_parents
          after_save :add_clt_journal_detail
          after_save :suppress_clt_journal_notification
          after_save :save_clt_journal_details

          validate :block_closing_if_checklist_tree_incomplete

          safe_attributes 'checklist_trees_attributes',
            if: lambda { |issue, user|
              user.allowed_to?(:done_checklists_tree, issue.project) ||
              user.allowed_to?(:edit_checklists_tree, issue.project)
            }
        end
      end

      module InstanceMethods
        def add_clt_journal_detail
          old_json = instance_variable_get(:@old_checklist_trees_json)
          return unless old_json
          return unless RedmineChecklistsTree.save_log?

          new_json = checklist_trees.reload.to_json
          return if clt_normalize(old_json) == clt_normalize(new_json)

          journal = instance_variable_get(:@current_journal)
          return unless journal

          journal.details.build(
            property:  'attr',
            prop_key:  'checklist_tree',
            old_value: old_json,
            value:     new_json
          )
        rescue => e
          Rails.logger.error "ChecklistTree add_clt_journal_detail error: #{e.message}"
        end

        # journal.save! で Redmine の after_create_commit :send_notification が
        # トランザクションcommit時に journal.notify? を評価してメール送信するため、
        # ここで notify を書き換えれば、create_journal が既に journal.save 済みでも抑止できる。
        # ただし journal にチェックリスト以外の変更（他の属性変更やコメント）が
        # 相乗りしている場合は、それらの通知まで抑止してしまうため対象外とする。
        def suppress_clt_journal_notification
          journal = instance_variable_get(:@current_journal)
          return unless journal
          return if RedmineChecklistsTree.notify?
          return if journal.details.empty?
          return unless journal.notes.blank? && journal.details.all? { |d| d.prop_key == 'checklist_tree' }

          journal.notify = false
        rescue => e
          Rails.logger.error "ChecklistTree suppress_clt_journal_notification error: #{e.message}"
        end

        def save_clt_journal_details
          j = instance_variable_get(:@current_journal)
          return unless j
          details = j.details.select { |d| d.prop_key == 'checklist_tree' && d.new_record? }
          return if details.empty?

          if j.persisted?
            # コメントや他の変更と一緒の保存。本体の create_journal が先に履歴を保存しているので、足した分だけ保存する
            details.each(&:save!)
          else
            j.save
          end
        rescue => e
          Rails.logger.error "ChecklistTree save_clt_journal error: #{e.message}"
        end

        # 項目の保存は「削除 → 残りの保存」の順で動く。削除する項目から別の親へ移した子が
        # dependent: :destroy で一緒に消えないよう、先に DB の親を付け替える。
        # 移した先が新しい親なら、ここでは親なしになり、保存後に resolve_clt_tmp_parents が付け直す。
        # 失敗したら保存ごと取り消す（子が消えるより安全）ので rescue しない
        def detach_moved_clt_children
          items  = checklist_trees.to_a
          doomed = items.select(&:marked_for_destruction?).map(&:id)
          return if doomed.empty?

          items.each do |t|
            next if t.new_record? || t.marked_for_destruction?
            next unless t.parent_id_changed? && doomed.include?(t.parent_id_in_database)
            ChecklistTree.where(id: t.id).update_all(parent_id: t.parent_id)
          end
        end

        # 保存後：生のattrハッシュを使ってtmpキーを実IDに解決
        def resolve_clt_tmp_parents
          raw = instance_variable_get(:@clt_raw_attrs)
          return unless raw.is_a?(Hash)
          instance_variable_set(:@clt_raw_attrs, nil)

          # tmp_parent_idを持つ子を特定
          children_to_resolve = raw.select { |_k, v| v['parent_id'].to_s.start_with?('tmp_') }
          return if children_to_resolve.empty?

          # form_key → real_id のマップを構築
          # 既存アイテム（idあり）: そのまま
          # 新規アイテム（idなし）: subject+positionでDB検索
          key_to_id = {}
          raw.each do |form_key, v|
            real_id = v['id'].present? ? v['id'].to_i : nil
            if real_id && real_id > 0
              key_to_id[form_key] = real_id
            else
              # 新規アイテム → 保存後のDBから探す
              item = checklist_trees.detect do |t|
                t.subject == v['subject'] &&
                t.position == v['position'].to_i &&
                t.id.present?
              end
              key_to_id[form_key] = item.id if item
            end
          end

          # 子のparent_idを実IDで更新
          children_to_resolve.each do |form_key, v|
            parent_tmp    = v['parent_id'].to_s
            parent_key    = parent_tmp.sub('tmp_', '')
            parent_real_id = key_to_id[parent_key]
            next unless parent_real_id

            child_real_id = key_to_id[form_key]
            next unless child_real_id

            ChecklistTree.where(id: child_real_id).update_all(parent_id: parent_real_id)
          end
        rescue => e
          Rails.logger.error "ChecklistTree resolve_clt_tmp_parents error: #{e.message}"
        end

        # 変更の有無を比べる形にする。position は値でなく「同じ親の中での順番」で比べる
        # （編集画面は開くたびに position を振り直すので、値は並べ替えなくても変わる）
        def clt_normalize(json)
          return [] if json.blank?
          data = JSON.parse(json)
          data = [data] unless data.is_a?(Array)
          items = data.map(&:symbolize_keys)
          rank  = {}
          items.group_by { |i| i[:parent_id] }.each_value do |g|
            g.sort_by { |i| [i[:position].to_i, i[:id].to_i] }.each_with_index { |i, n| rank[i[:id]] = n }
          end
          items.map { |i|
            { id: i[:id], subject: i[:subject],
              is_done: i[:is_done], parent_id: i[:parent_id], position: rank[i[:id]] }
          }.sort_by { |i| i[:id].to_i }
        rescue JSON::ParserError
          []
        end

        def block_closing_if_checklist_tree_incomplete
          return unless RedmineChecklistsTree.block_issue_closing?
          return unless status&.is_closed?
          # 未保存の項目は id が無いので、親子はフォームのキーで判定する。画面で削除した項目は数えない
          items       = checklist_trees.reject(&:marked_for_destruction?)
          parent_keys = items.map(&:clt_parent_key).compact
          leaves      = items.reject { |i| parent_keys.include?(i.clt_key) }
          return if leaves.empty?
          unless leaves.all?(&:is_done)
            errors.add(:base, I18n.t(:label_checklists_tree_must_complete))
          end
        end
      end
    end
  end
end

unless Issue.included_modules.include?(RedmineChecklistsTree::Patches::IssuePatch)
  Issue.send(:include, RedmineChecklistsTree::Patches::IssuePatch)
end
