require_dependency 'settings_controller'

module RedmineChecklistsTree
  module Patches
    module SettingsControllerPatch
      def self.included(base)
        base.class_eval do
          before_action :validate_checklists_tree_settings, only: [:plugin]
        end
      end

      private

      # JS無効時の保険。矛盾設定（notify=ON かつ save_log=OFF）を弾く。
      # Redmineコアにプラグイン設定の検証フックが無いため、保存アクション自体をパッチする。
      def validate_checklists_tree_settings
        return unless params[:id] == 'redmine_checklists_tree' && request.post?

        settings = params[:settings] || {}
        save_log = settings[:save_log].to_i > 0
        notify   = settings[:notify].to_i > 0

        if notify && !save_log
          flash[:error] = l(:error_checklists_tree_save_log_required_for_notify)
          redirect_to plugin_settings_path(params[:id])
        end
      end
    end
  end
end

unless SettingsController.included_modules.include?(RedmineChecklistsTree::Patches::SettingsControllerPatch)
  SettingsController.send(:include, RedmineChecklistsTree::Patches::SettingsControllerPatch)
end
