class ChecklistTree < ApplicationRecord
  include Redmine::SafeAttributes

  belongs_to :issue
  belongs_to :author, class_name: 'User', foreign_key: 'author_id', optional: true
  belongs_to :parent,   class_name: 'ChecklistTree', foreign_key: 'parent_id', optional: true
  has_many   :children, class_name: 'ChecklistTree', foreign_key: 'parent_id', dependent: :destroy

  validates :subject,  presence: true, length: { maximum: 512 }
  validates :position, numericality: { only_integer: true, allow_nil: true }
  validate  :parent_must_belong_to_same_issue
  validate  :issue_must_not_change
  # API（ChecklistsTreeController の create・update）だけで見る。編集フォームの DnD では
  # 子を全部外した親を別の親の下に移す操作を 1 回で保存できるので、常時の validate にはしない
  validate  :api_parent_must_be_top_level, on: :api

  # 編集フォームのキー（保存しない）。Issue#checklist_trees_attributes= が入れる
  #   clt_form_key:       未保存の項目の、フォーム上のキー
  #   clt_parent_tmp_key: 親が未保存のとき、親のキー（tmp_<親の clt_form_key>）
  attr_accessor :clt_form_key, :clt_parent_tmp_key

  safe_attributes 'subject', 'position', 'is_done', 'parent_id',
                  'clt_form_key', 'clt_parent_tmp_key'

  def project
    issue.project if issue
  end

  # フォーム上の自分のキー。未保存の項目は id が無いので tmp_ 付きのキーで表す
  def clt_key
    new_record? ? "tmp_#{clt_form_key}" : id.to_s
  end

  # フォーム上の親のキー。親が無ければ nil
  def clt_parent_key
    clt_parent_tmp_key.presence || parent_id&.to_s
  end

  def parent?
    children.any?
  end

  def child?
    parent_id.present?
  end

  # 子が全員チェック済みなら true
  def all_children_done?
    children.any? && children.all?(&:is_done)
  end

  # 親のis_doneを子の状態に合わせて更新
  def sync_parent_done!
    return unless parent
    new_state = parent.all_children_done?
    parent.update_column(:is_done, new_state) if parent.is_done != new_state
  end

  # 親ONで全子をONに、親OFFで全子をOFFに
  def cascade_to_children!(state)
    children.each do |child|
      child.update_column(:is_done, state)
    end
  end

  def self.recalc_done_ratio(issue)
    config = ChecklistTreeConfig.for_issue(issue.id)
    return unless config.persisted? && config.use_done_ratio
    return unless Setting.issue_done_ratio == 'issue_field'

    items = issue.checklist_trees.reload
    leaves = items.reject { |i| items.any? { |c| c.parent_id == i.id } }
    return if leaves.empty?

    ratio = (leaves.count(&:is_done) * 100) / leaves.count
    issue.update_column(:done_ratio, ratio)
  end

  private

  # 親は存在し、同じチケットの項目であること
  def parent_must_belong_to_same_issue
    return if parent_id.blank?

    if parent.nil?
      errors.add(:base, ::I18n.t(:error_checklists_tree_parent_not_found))
    elsif parent.issue_id != issue_id
      errors.add(:base, ::I18n.t(:error_checklists_tree_parent_other_issue))
    end
  end

  # 親子は 2 段まで: 自分自身・親を持つ項目を親にできない。子を持つ項目に親を付けられない
  def api_parent_must_be_top_level
    return if parent_id.blank?

    if persisted? && parent_id == id
      errors.add(:base, ::I18n.t(:error_checklists_tree_parent_self))
    elsif parent && parent.parent_id.present?
      errors.add(:base, ::I18n.t(:error_checklists_tree_parent_not_top_level))
    elsif persisted? && children.exists?
      errors.add(:base, ::I18n.t(:error_checklists_tree_has_children))
    end
  end

  # 保存済みの項目のチケットは変えない
  def issue_must_not_change
    errors.add(:issue_id, :invalid) if persisted? && issue_id_changed?
  end
end
