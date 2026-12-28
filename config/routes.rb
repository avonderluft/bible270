# frozen_string_literal: true

# Rails routes are intentionally kept in one cohesive DSL block.
Bible270::Engine.routes.draw do # rubocop:disable Metrics/BlockLength
  root to: 'days#index'
  get 'scripture-frame', to: 'scripture_frames#show', as: :scripture_frame, defaults: { format: 'json' }
  get 'scripture-frame/theme/:theme', to: 'scripture_frames#theme', as: :theme_scripture_frame, defaults: { format: 'json' }

  get 'day/:day', to: 'days#show', as: :day, constraints: { day: %r{\d+} }

  # :part is the chapter within the reading; omitted means the first.
  post   'day/:day/toggle/:track/:part', to: 'checkoffs#toggle', as: :toggle_checkoff_part,
                                         constraints: { day: %r{\d+}, part: %r{\d+} }
  post   'day/:day/toggle/:track', to: 'checkoffs#toggle', as: :toggle_checkoff,
                                   constraints: { day: %r{\d+} }
  post   'day/:day/comments',      to: 'comments#create',  as: :day_comments,
                                   constraints: { day: %r{\d+} }
  post   'comments/preview',       to: 'comments#preview', as: :comment_preview
  post   'comments/:id/like',      to: 'likes#toggle',     as: :like_comment
  patch  'comments/:id',           to: 'comments#update'
  delete 'comments/:id',           to: 'comments#destroy', as: :comment

  # Server-to-server requests use signed instance credentials, never browser sessions.
  post 'progress-sync/lookup', to: 'progress_sync#lookup', defaults: { format: :json }
  post 'progress-sync/complete', to: 'progress_sync#complete', defaults: { format: :json }

  # Admin panel — configured site-admins and readers granted admin access.
  post 'admin/readers/:reader_id/progress-sync/lookup', to: 'admin_progress_syncs#lookup', as: :lookup_admin_reader_progress_sync
  post 'admin/readers/:reader_id/progress-sync', to: 'admin_progress_syncs#create', as: :admin_reader_progress_syncs
  post 'admin/readers/:reader_id/progress-sync/:id/copy', to: 'admin_progress_syncs#copy', as: :copy_admin_reader_progress_sync
  delete 'admin/readers/:reader_id/progress-sync/:id', to: 'admin_progress_syncs#destroy', as: :admin_reader_progress_sync
  patch 'admin/scripture-frame-defaults/:id', to: 'admin_scripture_frames#update_default', as: :admin_default_scripture_frame
  resources :admin_scripture_frames, path: 'admin/scripture-frames', only: %i[index new create edit update destroy]
  get    'admin',                        to: 'admin#index',            as: :admin
  patch  'admin/view',                   to: 'admin#update_view',      as: :admin_view
  get    'admin/readers/:id',            to: 'admin#show',             as: :admin_reader
  delete 'admin/readers/:id',            to: 'admin#destroy'
  patch  'admin/readers/:id/role',       to: 'admin_roles#update', as: :admin_reader_role
  patch  'admin/readers/:id/participation', to: 'admin#update_participation', as: :admin_reader_participation
  patch  'admin/readers/:id/plus95', to: 'admin#update_reader_plus95', as: :admin_reader_plus95
  patch  'admin/readers/:id/profile', to: 'admin#update_profile', as: :admin_reader_profile
  patch  'admin/readers/:id/theme', to: 'admin#update_theme', as: :admin_reader_theme
  patch  'admin/readers/:id/notifications', to: 'admin#update_notifications', as: :admin_reader_notifications
  patch  'admin/readers/:id/completion-animation', to: 'admin#update_completion_animation',
                                                   as: :admin_reader_completion_animation
  delete 'admin/readers/:id/avatar',     to: 'admin#remove_avatar', as: :admin_reader_avatar
  patch  'admin/readers/:id/version',    to: 'admin#update_bible_version', as: :admin_reader_version
  patch  'admin/readers/:id/start',      to: 'admin#update_start',     as: :admin_reader_start
  patch  'admin/readers/:id/through',    to: 'admin#complete_through', as: :admin_reader_through
  post   'admin/readers/:id/days/:day',  to: 'admin#toggle_day',       as: :admin_reader_day

  post   'admin/restart',                to: 'admin#restart',          as: :admin_restart
  post   'admin/revert',                 to: 'admin#revert',           as: :admin_revert
  post   'admin/broadcast',              to: 'admin#broadcast',        as: :admin_broadcast
  patch  'admin/enrollment',             to: 'admin#update_enrollment', as: :admin_enrollment
  patch  'admin/run-start',              to: 'admin#update_run_start', as: :admin_run_start
  delete 'admin/run-start',              to: 'admin#reset_run_start'
  patch  'admin/run-plus95',             to: 'admin#update_plus95', as: :admin_run_plus95
  get    'admin/comments',               to: 'admin#comments',         as: :admin_comments
  patch  'admin/comments/:id/hide',      to: 'admin#hide_comment',     as: :admin_hide_comment
  patch  'admin/comments/:id/unhide',    to: 'admin#unhide_comment',   as: :admin_unhide_comment
  delete 'admin/comments/:id',           to: 'admin#destroy_comment',  as: :admin_comment

  get   'profile',                       to: 'profiles#edit', as: :profile
  patch 'profile',                       to: 'profiles#update'
  patch 'profile/theme',                 to: 'profiles#update_theme', as: :profile_theme
  patch 'profile/plus95',                to: 'profiles#update_plus95', as: :profile_plus95
  post  'profile/restart',               to: 'profiles#restart', as: :profile_restart
  delete 'profile/avatar', to: 'profiles#remove_avatar', as: :profile_avatar

  get 'reflections', to: 'comments#index', as: :reflections

  get 'progress', to: 'readers#progress', as: :progress
  get 'progress/print', to: 'readers#print_progress', as: :print_progress

  get 'community', to: 'readers#index', as: :community
  get 'mention-suggestions', to: 'readers#mention_suggestions', as: :mention_suggestions, defaults: { format: :json }
  get 'readers/:id', to: 'readers#show', as: :reader

  # Built-in OmniAuth sign-in. The request phase (POST <mount>/auth/:provider)
  # is handled by the OmniAuth middleware in the host app, not by these routes.
  get    'sign_in',                 to: 'sessions#new', as: :sign_in
  get    'session/refresh',         to: 'sessions#refresh', as: :refresh_session

  # Email (magic link) sign-in, for readers without a social account.
  post   'sign_in/email',           to: 'sessions#email_link',     as: :email_sign_in_link
  get    'sign_in/email/:token',    to: 'sessions#email_callback', as: :email_sign_in
  get    'auth/:provider/callback', to: 'sessions#create'
  post   'auth/:provider/callback', to: 'sessions#create'
  get    'auth/failure',            to: 'sessions#failure'
  delete 'sign_out',                to: 'sessions#destroy', as: :sign_out
end
