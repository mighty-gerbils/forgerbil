CREATE TABLE abuse_report ( id bigint NOT NULL, status integer DEFAULT 1 NOT NULL, reporter_id bigint NOT NULL, content_type integer NOT NULL, content_id bigint NOT NULL, category integer NOT NULL, remarks character varying(500), shadow_copy_id bigint, created_unix bigint NOT NULL, resolved_unix bigint )
CREATE SEQUENCE abuse_report_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE abuse_report_id_seq OWNED BY abuse_report.id
CREATE TABLE abuse_report_shadow_copy ( id bigint NOT NULL, raw_value text NOT NULL, created_unix bigint NOT NULL )
CREATE SEQUENCE abuse_report_shadow_copy_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE abuse_report_shadow_copy_id_seq OWNED BY abuse_report_shadow_copy.id
CREATE TABLE access ( id bigint NOT NULL, user_id bigint, repo_id bigint, mode integer )
CREATE SEQUENCE access_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE access_id_seq OWNED BY access.id
CREATE TABLE access_token ( id bigint NOT NULL, uid bigint, name character varying(255), token_hash character varying(255), token_salt character varying(255), token_last_eight character varying(255), scope character varying(255), created_unix bigint, updated_unix bigint, resource_all_repos boolean DEFAULT true NOT NULL )
CREATE SEQUENCE access_token_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE access_token_id_seq OWNED BY access_token.id
CREATE TABLE access_token_resource_repo ( id bigint NOT NULL, token_id bigint NOT NULL, repo_id bigint NOT NULL, created_unix bigint NOT NULL )
CREATE SEQUENCE access_token_resource_repo_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE access_token_resource_repo_id_seq OWNED BY access_token_resource_repo.id
CREATE TABLE action ( id bigint NOT NULL, user_id bigint, op_type integer, act_user_id bigint, repo_id bigint, comment_id bigint, ref_name character varying(255), is_private boolean DEFAULT false NOT NULL, content text, created_unix bigint )
CREATE TABLE action_artifact ( id bigint NOT NULL, run_id bigint, runner_id bigint, repo_id bigint, owner_id bigint, commit_sha character varying(255), storage_path character varying(255), file_size bigint, file_compressed_size bigint, content_encoding character varying(255), artifact_path character varying(255), artifact_name character varying(255), status bigint, created_unix bigint, updated_unix bigint, expired_unix bigint )
CREATE SEQUENCE action_artifact_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_artifact_id_seq OWNED BY action_artifact.id
CREATE SEQUENCE action_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_id_seq OWNED BY action.id
CREATE TABLE action_run ( id bigint NOT NULL, title character varying(255), repo_id bigint, owner_id bigint, workflow_id character varying(255), workflow_directory character varying(255) DEFAULT '.forgejo/workflows'::character varying NOT NULL, index bigint, trigger_user_id bigint, schedule_id bigint, ref character varying(255), commit_sha character varying(255), workflow_source_commit character varying(255), event character varying(255), event_payload text, trigger_event character varying(255), status integer, version integer DEFAULT 0, started bigint, stopped bigint, previous_duration bigint, created bigint, updated bigint, notify_email boolean, is_fork_pull_request boolean, pull_request_poster_id bigint, pull_request_id bigint, need_approval boolean, approved_by bigint, concurrency_group character varying(255), concurrency_type integer, pre_execution_error text, pre_execution_error_code bigint, pre_execution_error_details text, pre_execution_warning_codes text, pre_execution_warning_details text, priority integer DEFAULT 0 NOT NULL, prioritize boolean DEFAULT false NOT NULL )
CREATE SEQUENCE action_run_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_run_id_seq OWNED BY action_run.id
CREATE TABLE action_run_index ( group_id bigint NOT NULL, max_index bigint )
CREATE TABLE action_run_job ( id bigint NOT NULL, run_id bigint, repo_id bigint, owner_id bigint, commit_sha character varying(255), is_fork_pull_request boolean, name character varying(255), attempt bigint, handle character varying(255), workflow_payload bytea, job_id character varying(255), job_namespace character varying(255), needs text, runs_on text, task_id bigint, status integer, started bigint, stopped bigint, created bigint, updated bigint )
CREATE SEQUENCE action_run_job_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_run_job_id_seq OWNED BY action_run_job.id
CREATE TABLE action_runner ( id bigint NOT NULL, uuid character(36), name character varying(255), version character varying(64), owner_id bigint, repo_id bigint, description text, base integer, repo_range character varying(255), token_hash character varying(255), token_salt character varying(255), last_online bigint, last_active bigint, agent_labels text, ephemeral boolean DEFAULT false NOT NULL, created bigint, updated bigint, deleted bigint )
CREATE SEQUENCE action_runner_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_runner_id_seq OWNED BY action_runner.id
CREATE TABLE action_runner_token ( id bigint NOT NULL, token character varying(255), owner_id bigint, repo_id bigint, is_active boolean, created bigint, updated bigint )
CREATE SEQUENCE action_runner_token_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_runner_token_id_seq OWNED BY action_runner_token.id
CREATE TABLE action_schedule ( id bigint NOT NULL, title character varying(255), repo_id bigint, owner_id bigint, workflow_id character varying(255), workflow_directory character varying(255) DEFAULT '.forgejo/workflows'::character varying NOT NULL, trigger_user_id bigint, ref character varying(255), commit_sha character varying(255), event character varying(255), event_payload text, content bytea, created bigint, updated bigint )
CREATE SEQUENCE action_schedule_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_schedule_id_seq OWNED BY action_schedule.id
CREATE TABLE action_schedule_spec ( id bigint NOT NULL, repo_id bigint, schedule_id bigint, next bigint, prev bigint, spec character varying(255), time_zone character varying(255), created bigint, updated bigint )
CREATE SEQUENCE action_schedule_spec_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_schedule_spec_id_seq OWNED BY action_schedule_spec.id
CREATE TABLE action_task ( id bigint NOT NULL, job_id bigint, attempt bigint, runner_id bigint, status integer, started bigint, stopped bigint, repo_id bigint, owner_id bigint, commit_sha character varying(255), is_fork_pull_request boolean, token_hash character varying(255), token_salt character varying(255), token_last_eight character varying(255), log_filename character varying(255), log_in_storage boolean, log_length bigint, log_size bigint, log_indexes bytea, log_expired boolean, runner_request_key character varying(255), created bigint, updated bigint )
CREATE SEQUENCE action_task_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_task_id_seq OWNED BY action_task.id
CREATE TABLE action_task_output ( id bigint NOT NULL, task_id bigint, output_key character varying(255), output_value text )
CREATE SEQUENCE action_task_output_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_task_output_id_seq OWNED BY action_task_output.id
CREATE TABLE action_task_step ( id bigint NOT NULL, name character varying(255), task_id bigint, index bigint, repo_id bigint, status integer, log_index bigint, log_length bigint, started bigint, stopped bigint, created bigint, updated bigint )
CREATE SEQUENCE action_task_step_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_task_step_id_seq OWNED BY action_task_step.id
CREATE TABLE action_task_step_summary ( id bigint NOT NULL, step_id bigint NOT NULL, task_id bigint NOT NULL, repo_id bigint NOT NULL, content text NOT NULL )
CREATE SEQUENCE action_task_step_summary_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_task_step_summary_id_seq OWNED BY action_task_step_summary.id
CREATE TABLE action_tasks_version ( id bigint NOT NULL, owner_id bigint, repo_id bigint, version bigint, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE action_tasks_version_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_tasks_version_id_seq OWNED BY action_tasks_version.id
CREATE TABLE action_user ( id bigint NOT NULL, user_id bigint, repo_id bigint, trusted_with_pull_requests boolean, last_access bigint )
CREATE SEQUENCE action_user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_user_id_seq OWNED BY action_user.id
CREATE TABLE action_variable ( id bigint NOT NULL, owner_id bigint, repo_id bigint, name character varying(255) NOT NULL, data text NOT NULL, created_unix bigint NOT NULL, updated_unix bigint )
CREATE SEQUENCE action_variable_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE action_variable_id_seq OWNED BY action_variable.id
CREATE TABLE app_state ( id character varying(200) NOT NULL, revision bigint, content text )
CREATE TABLE attachment ( id bigint NOT NULL, uuid uuid, uploader_id bigint DEFAULT 0, repo_id bigint, issue_id bigint, release_id bigint, comment_id bigint, name character varying(255), download_count bigint DEFAULT 0, size bigint DEFAULT 0, created_unix bigint, external_url character varying(255) )
CREATE SEQUENCE attachment_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE attachment_id_seq OWNED BY attachment.id
CREATE TABLE authorized_integ_resource_repo ( id bigint NOT NULL, integ_id bigint NOT NULL, repo_id bigint NOT NULL, created_unix bigint NOT NULL )
CREATE SEQUENCE authorized_integ_resource_repo_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE authorized_integ_resource_repo_id_seq OWNED BY authorized_integ_resource_repo.id
CREATE TABLE authorized_integration ( id bigint NOT NULL, user_id bigint NOT NULL, scope character varying(255) NOT NULL, resource_all_repos boolean NOT NULL, name character varying(255), description text, ui character varying(255) DEFAULT 'generic'::character varying NOT NULL, issuer character varying(255) NOT NULL, audience character varying(255) NOT NULL, claim_rules json NOT NULL, created_unix bigint NOT NULL, updated_unix bigint NOT NULL )
CREATE SEQUENCE authorized_integration_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE authorized_integration_id_seq OWNED BY authorized_integration.id
CREATE TABLE badge ( id bigint NOT NULL, description character varying(255), image_url character varying(255) )
CREATE SEQUENCE badge_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE badge_id_seq OWNED BY badge.id
CREATE TABLE branch ( id bigint NOT NULL, repo_id bigint, name character varying(255) NOT NULL, commit_id character varying(255), commit_message text, pusher_id bigint, is_deleted boolean, deleted_by_id bigint, deleted_unix bigint, commit_time bigint, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE branch_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE branch_id_seq OWNED BY branch.id
CREATE TABLE collaboration ( id bigint NOT NULL, repo_id bigint NOT NULL, user_id bigint NOT NULL, mode integer DEFAULT 2 NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE collaboration_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE collaboration_id_seq OWNED BY collaboration.id
CREATE TABLE comment ( id bigint NOT NULL, type integer, poster_id bigint, original_author character varying(255), original_author_id bigint, issue_id bigint, label_id bigint, old_project_id bigint, project_id bigint, old_milestone_id bigint, milestone_id bigint, time_id bigint, assignee_id bigint, removed_assignee boolean, assignee_team_id bigint DEFAULT 0 NOT NULL, resolve_doer_id bigint, old_title character varying(255), new_title character varying(255), old_ref character varying(255), new_ref character varying(255), dependent_issue_id bigint, commit_id bigint, line bigint, extra_lines_count bigint DEFAULT 0 NOT NULL, tree_path character varying(255), content text, content_version integer DEFAULT 0 NOT NULL, patch text, created_unix bigint, updated_unix bigint, commit_sha character varying(64), review_id bigint, invalidated boolean, ref_repo_id bigint, ref_issue_id bigint, ref_comment_id bigint, ref_action smallint, ref_is_pull boolean )
CREATE SEQUENCE comment_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE comment_id_seq OWNED BY comment.id
CREATE TABLE commit_status ( id bigint NOT NULL, index bigint, repo_id bigint, state character varying(7) NOT NULL, sha character varying(64) NOT NULL, target_url text, description text, context_hash character varying(64), context text, creator_id bigint, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE commit_status_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE commit_status_id_seq OWNED BY commit_status.id
CREATE TABLE commit_status_index ( id bigint NOT NULL, repo_id bigint, sha character varying(255), max_index bigint )
CREATE SEQUENCE commit_status_index_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE commit_status_index_id_seq OWNED BY commit_status_index.id
CREATE TABLE commit_status_summary ( id bigint NOT NULL, repo_id bigint, sha character varying(64) NOT NULL, state character varying(7) NOT NULL, target_url text )
CREATE SEQUENCE commit_status_summary_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE commit_status_summary_id_seq OWNED BY commit_status_summary.id
CREATE TABLE dbfs_data ( id bigint NOT NULL, revision bigint NOT NULL, meta_id bigint NOT NULL, blob_offset bigint NOT NULL, blob_size bigint NOT NULL, blob_data bytea NOT NULL )
CREATE SEQUENCE dbfs_data_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE dbfs_data_id_seq OWNED BY dbfs_data.id
CREATE TABLE dbfs_meta ( id bigint NOT NULL, full_path character varying(500) NOT NULL, block_size bigint NOT NULL, file_size bigint NOT NULL, create_timestamp bigint NOT NULL, modify_timestamp bigint NOT NULL )
CREATE SEQUENCE dbfs_meta_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE dbfs_meta_id_seq OWNED BY dbfs_meta.id
CREATE TABLE deploy_key ( id bigint NOT NULL, key_id bigint, repo_id bigint, name character varying(255), fingerprint character varying(255), mode integer DEFAULT 1 NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE deploy_key_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE deploy_key_id_seq OWNED BY deploy_key.id
CREATE TABLE email_address ( id bigint NOT NULL, uid bigint NOT NULL, email character varying(255) NOT NULL, lower_email character varying(255) NOT NULL, is_activated boolean, is_primary boolean DEFAULT false NOT NULL )
CREATE SEQUENCE email_address_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE email_address_id_seq OWNED BY email_address.id
CREATE TABLE email_hash ( hash character varying(32) NOT NULL, email character varying(255) NOT NULL )
CREATE TABLE external_login_user ( external_id character varying(255) NOT NULL, user_id bigint NOT NULL, login_source_id bigint NOT NULL, raw_data json, provider character varying(25), email character varying(255), name character varying(255), first_name character varying(255), last_name character varying(255), nick_name character varying(255), description character varying(255), avatar_url text, location character varying(255), access_token text, access_token_secret text, refresh_token text, expires_at timestamp without time zone )
CREATE TABLE federated_user ( id bigint NOT NULL, user_id bigint NOT NULL, external_id character varying(255) NOT NULL, federation_host_id bigint NOT NULL, key_id character varying(255), public_key bytea, inbox_path character varying(255), normalized_original_url character varying(255) )
CREATE TABLE federated_user_activity ( id bigint NOT NULL, user_id bigint NOT NULL, actor_id bigint, actor_uri character varying(255), note_content text, note_url character varying(255), original_note text, created bigint )
CREATE SEQUENCE federated_user_activity_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE federated_user_activity_id_seq OWNED BY federated_user_activity.id
CREATE TABLE federated_user_follower ( id bigint NOT NULL, followed_user_id bigint NOT NULL, following_user_id bigint NOT NULL )
CREATE SEQUENCE federated_user_follower_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE federated_user_follower_id_seq OWNED BY federated_user_follower.id
CREATE SEQUENCE federated_user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE federated_user_id_seq OWNED BY federated_user.id
CREATE TABLE federation_host ( id bigint NOT NULL, host_fqdn character varying(255) NOT NULL, host_port bigint DEFAULT 443 NOT NULL, software_name character varying(255), host_schema character varying(255) DEFAULT 'https'::character varying NOT NULL, latest_activity timestamp without time zone NOT NULL, key_id character varying(255), public_key bytea, created bigint, updated bigint )
CREATE SEQUENCE federation_host_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE federation_host_id_seq OWNED BY federation_host.id
CREATE TABLE follow ( id bigint NOT NULL, user_id bigint, follow_id bigint, created_unix bigint )
CREATE SEQUENCE follow_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE follow_id_seq OWNED BY follow.id
CREATE TABLE following_repo ( id bigint NOT NULL, repo_id bigint NOT NULL, external_id character varying(255) NOT NULL, federation_host_id bigint NOT NULL, uri character varying(255) )
CREATE SEQUENCE following_repo_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE following_repo_id_seq OWNED BY following_repo.id
CREATE TABLE forgejo_auth_token ( id bigint NOT NULL, uid bigint, lookup_key character varying(255), hashed_validator character varying(255), purpose character varying(255) DEFAULT 'long_term_authorization'::character varying NOT NULL, login_source_id bigint, expiry bigint )
CREATE SEQUENCE forgejo_auth_token_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgejo_auth_token_id_seq OWNED BY forgejo_auth_token.id
CREATE TABLE forgejo_blocked_user ( id bigint NOT NULL, block_id bigint, user_id bigint, created_unix bigint )
CREATE SEQUENCE forgejo_blocked_user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgejo_blocked_user_id_seq OWNED BY forgejo_blocked_user.id
CREATE TABLE forgejo_migration ( id character varying(255) NOT NULL, created_unix bigint )
CREATE TABLE forgejo_repo_flag ( id bigint NOT NULL, repo_id bigint, name character varying(255) )
CREATE SEQUENCE forgejo_repo_flag_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgejo_repo_flag_id_seq OWNED BY forgejo_repo_flag.id
CREATE TABLE forgejo_sem_ver ( version character varying(255) )
CREATE TABLE forgejo_version ( id bigint NOT NULL, version bigint )
CREATE SEQUENCE forgejo_version_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgejo_version_id_seq OWNED BY forgejo_version.id
CREATE TABLE gpg_key ( id bigint NOT NULL, owner_id bigint NOT NULL, key_id character(16) NOT NULL, primary_key_id character(16), content text NOT NULL, created_unix bigint, expired_unix bigint, added_unix bigint, emails text, verified boolean DEFAULT false NOT NULL, can_sign boolean, can_encrypt_comms boolean, can_encrypt_storage boolean, can_certify boolean )
CREATE SEQUENCE gpg_key_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE gpg_key_id_seq OWNED BY gpg_key.id
CREATE TABLE gpg_key_import ( key_id character(16) NOT NULL, content text NOT NULL )
CREATE TABLE hook_task ( id bigint NOT NULL, hook_id bigint, uuid character varying(255), payload_content text, payload_version integer DEFAULT 1, event_type character varying(255), is_delivered boolean, delivered bigint, is_succeed boolean, request_content text, response_content text )
CREATE SEQUENCE hook_task_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE hook_task_id_seq OWNED BY hook_task.id
CREATE TABLE issue ( id bigint NOT NULL, repo_id bigint, index bigint, poster_id bigint, original_author character varying(255), original_author_id bigint, name character varying(255), content text, content_version integer DEFAULT 0 NOT NULL, milestone_id bigint, priority integer, is_closed boolean, is_pull boolean, num_comments integer, ref character varying(255), pin_order integer DEFAULT 0, deadline_unix bigint, created bigint, created_unix bigint, updated_unix bigint, closed_unix bigint, is_locked boolean DEFAULT false NOT NULL )
CREATE TABLE issue_assignees ( id bigint NOT NULL, assignee_id bigint, issue_id bigint )
CREATE SEQUENCE issue_assignees_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_assignees_id_seq OWNED BY issue_assignees.id
CREATE TABLE issue_content_history ( id bigint NOT NULL, poster_id bigint, issue_id bigint, comment_id bigint, edited_unix bigint, content_text text, is_first_created boolean, is_deleted boolean )
CREATE SEQUENCE issue_content_history_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_content_history_id_seq OWNED BY issue_content_history.id
CREATE TABLE issue_dependency ( id bigint NOT NULL, user_id bigint NOT NULL, issue_id bigint NOT NULL, dependency_id bigint NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE issue_dependency_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_dependency_id_seq OWNED BY issue_dependency.id
CREATE SEQUENCE issue_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_id_seq OWNED BY issue.id
CREATE TABLE issue_index ( group_id bigint NOT NULL, max_index bigint )
CREATE TABLE issue_label ( id bigint NOT NULL, issue_id bigint, label_id bigint )
CREATE SEQUENCE issue_label_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_label_id_seq OWNED BY issue_label.id
CREATE TABLE issue_user ( id bigint NOT NULL, uid bigint, issue_id bigint, is_read boolean, is_mentioned boolean )
CREATE SEQUENCE issue_user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_user_id_seq OWNED BY issue_user.id
CREATE TABLE issue_watch ( id bigint NOT NULL, user_id bigint NOT NULL, issue_id bigint NOT NULL, is_watching boolean NOT NULL, created_unix bigint NOT NULL, updated_unix bigint NOT NULL )
CREATE SEQUENCE issue_watch_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE issue_watch_id_seq OWNED BY issue_watch.id
CREATE TABLE label ( id bigint NOT NULL, repo_id bigint, org_id bigint, name character varying(255), exclusive boolean, description character varying(255), color character varying(7), num_issues integer, num_closed_issues integer, created_unix bigint, updated_unix bigint, archived_unix bigint )
CREATE SEQUENCE label_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE label_id_seq OWNED BY label.id
CREATE TABLE language_stat ( id bigint NOT NULL, repo_id bigint NOT NULL, commit_id character varying(255), is_primary boolean, language character varying(50) NOT NULL, size bigint DEFAULT 0 NOT NULL, created_unix bigint )
CREATE SEQUENCE language_stat_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE language_stat_id_seq OWNED BY language_stat.id
CREATE TABLE lfs_lock ( id bigint NOT NULL, repo_id bigint NOT NULL, owner_id bigint NOT NULL, path text, created timestamp without time zone )
CREATE SEQUENCE lfs_lock_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE lfs_lock_id_seq OWNED BY lfs_lock.id
CREATE TABLE lfs_meta_object ( id bigint NOT NULL, oid character varying(255) NOT NULL, size bigint NOT NULL, repository_id bigint NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE lfs_meta_object_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE lfs_meta_object_id_seq OWNED BY lfs_meta_object.id
CREATE TABLE login_source ( id bigint NOT NULL, type integer, name character varying(255), is_active boolean DEFAULT false NOT NULL, is_sync_enabled boolean DEFAULT false NOT NULL, cfg text, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE login_source_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE login_source_id_seq OWNED BY login_source.id
CREATE TABLE milestone ( id bigint NOT NULL, repo_id bigint, name character varying(255), content text, is_closed boolean, num_issues integer, num_closed_issues integer, completeness integer, created_unix bigint, updated_unix bigint, deadline_unix bigint, closed_date_unix bigint )
CREATE SEQUENCE milestone_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE milestone_id_seq OWNED BY milestone.id
CREATE TABLE mirror ( id bigint NOT NULL, repo_id bigint, "interval" bigint, enable_prune boolean DEFAULT true NOT NULL, updated_unix bigint, next_update_unix bigint, lfs_enabled boolean DEFAULT false NOT NULL, lfs_endpoint text, encrypted_remote_address bytea )
CREATE SEQUENCE mirror_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE mirror_id_seq OWNED BY mirror.id
CREATE TABLE notice ( id bigint NOT NULL, type integer, description text, created_unix bigint )
CREATE SEQUENCE notice_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE notice_id_seq OWNED BY notice.id
CREATE TABLE notification ( id bigint NOT NULL, user_id bigint NOT NULL, repo_id bigint NOT NULL, status smallint NOT NULL, source smallint NOT NULL, issue_id bigint NOT NULL, comment_id bigint, created_unix bigint NOT NULL, updated_unix bigint NOT NULL )
CREATE SEQUENCE notification_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE notification_id_seq OWNED BY notification.id
CREATE TABLE oauth2_application ( id bigint NOT NULL, uid bigint, name character varying(255), client_id character varying(255), client_secret character varying(255), confidential_client boolean DEFAULT true NOT NULL, redirect_uris text, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE oauth2_application_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE oauth2_application_id_seq OWNED BY oauth2_application.id
CREATE TABLE oauth2_authorization_code ( id bigint NOT NULL, grant_id bigint, code character varying(255), code_challenge character varying(255), code_challenge_method character varying(255), redirect_uri character varying(255), valid_until bigint )
CREATE SEQUENCE oauth2_authorization_code_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE oauth2_authorization_code_id_seq OWNED BY oauth2_authorization_code.id
CREATE TABLE oauth2_grant ( id bigint NOT NULL, user_id bigint, application_id bigint, counter bigint DEFAULT 1 NOT NULL, scope text, nonce text, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE oauth2_grant_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE oauth2_grant_id_seq OWNED BY oauth2_grant.id
CREATE TABLE org_user ( id bigint NOT NULL, uid bigint, org_id bigint, is_public boolean )
CREATE SEQUENCE org_user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE org_user_id_seq OWNED BY org_user.id
CREATE TABLE package ( id bigint NOT NULL, owner_id bigint NOT NULL, repo_id bigint, type character varying(255) NOT NULL, name character varying(255) NOT NULL, lower_name character varying(255) NOT NULL, semver_compatible boolean DEFAULT false NOT NULL, is_internal boolean DEFAULT false NOT NULL )
CREATE TABLE package_blob ( id bigint NOT NULL, size bigint DEFAULT 0 NOT NULL, hash_md5 character(32) NOT NULL, hash_sha1 character(40) NOT NULL, hash_sha256 character(64) NOT NULL, hash_sha512 character(128) NOT NULL, hash_blake2b character(128), created_unix bigint NOT NULL )
CREATE SEQUENCE package_blob_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE package_blob_id_seq OWNED BY package_blob.id
CREATE TABLE package_blob_upload ( id character varying(255) NOT NULL, bytes_received bigint DEFAULT 0 NOT NULL, hash_state_bytes bytea, created_unix bigint NOT NULL, updated_unix bigint NOT NULL )
CREATE TABLE package_cleanup_rule ( id bigint NOT NULL, enabled boolean DEFAULT false NOT NULL, owner_id bigint DEFAULT 0 NOT NULL, type character varying(255) NOT NULL, keep_count integer DEFAULT 0 NOT NULL, keep_last_download_days integer DEFAULT 0 NOT NULL, keep_pattern character varying(255) DEFAULT ''::character varying NOT NULL, remove_days integer DEFAULT 0 NOT NULL, remove_last_download_days integer DEFAULT 0 NOT NULL, remove_pattern character varying(255) DEFAULT ''::character varying NOT NULL, match_full_name boolean DEFAULT false NOT NULL, created_unix bigint DEFAULT 0 NOT NULL, updated_unix bigint DEFAULT 0 NOT NULL )
CREATE SEQUENCE package_cleanup_rule_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE package_cleanup_rule_id_seq OWNED BY package_cleanup_rule.id
CREATE TABLE package_file ( id bigint NOT NULL, version_id bigint NOT NULL, blob_id bigint NOT NULL, name character varying(255) NOT NULL, lower_name character varying(255) NOT NULL, composite_key character varying(255), is_lead boolean DEFAULT false NOT NULL, created_unix bigint NOT NULL )
CREATE SEQUENCE package_file_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE package_file_id_seq OWNED BY package_file.id
CREATE SEQUENCE package_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE package_id_seq OWNED BY package.id
CREATE TABLE package_property ( id bigint NOT NULL, ref_type bigint NOT NULL, ref_id bigint NOT NULL, name character varying(255) NOT NULL, value text NOT NULL )
CREATE SEQUENCE package_property_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE package_property_id_seq OWNED BY package_property.id
CREATE TABLE package_version ( id bigint NOT NULL, package_id bigint NOT NULL, creator_id bigint DEFAULT 0 NOT NULL, version character varying(255) NOT NULL, lower_version character varying(255) NOT NULL, created_unix bigint NOT NULL, is_internal boolean DEFAULT false NOT NULL, metadata_json text, download_count bigint DEFAULT 0 NOT NULL, last_download_unix bigint, total_size bigint DEFAULT 0 NOT NULL )
CREATE SEQUENCE package_version_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE package_version_id_seq OWNED BY package_version.id
CREATE TABLE project ( id bigint NOT NULL, title character varying(255) NOT NULL, description text, owner_id bigint, repo_id bigint, creator_id bigint NOT NULL, is_closed boolean, board_type bigint, card_type bigint, type bigint, created_unix bigint, updated_unix bigint, closed_date_unix bigint )
CREATE TABLE project_board ( id bigint NOT NULL, title character varying(255), "default" boolean DEFAULT false NOT NULL, sorting integer DEFAULT 0 NOT NULL, color character varying(7), project_id bigint NOT NULL, creator_id bigint NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE project_board_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE project_board_id_seq OWNED BY project_board.id
CREATE SEQUENCE project_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE project_id_seq OWNED BY project.id
CREATE TABLE project_issue ( id bigint NOT NULL, issue_id bigint NOT NULL, project_id bigint NOT NULL, project_board_id bigint NOT NULL, sorting bigint DEFAULT 0 NOT NULL )
CREATE SEQUENCE project_issue_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE project_issue_id_seq OWNED BY project_issue.id
CREATE TABLE protected_branch ( id bigint NOT NULL, repo_id bigint, branch_name character varying(255), can_push boolean DEFAULT false NOT NULL, enable_whitelist boolean, whitelist_user_i_ds text, whitelist_team_i_ds text, enable_merge_whitelist boolean DEFAULT false NOT NULL, whitelist_deploy_keys boolean DEFAULT false NOT NULL, merge_whitelist_user_i_ds text, merge_whitelist_team_i_ds text, enable_status_check boolean DEFAULT false NOT NULL, status_check_contexts text, enable_approvals_whitelist boolean DEFAULT false NOT NULL, approvals_whitelist_user_i_ds text, approvals_whitelist_team_i_ds text, required_approvals bigint DEFAULT 0 NOT NULL, block_on_rejected_reviews boolean DEFAULT false NOT NULL, block_on_official_review_requests boolean DEFAULT false NOT NULL, block_on_outdated_branch boolean DEFAULT false NOT NULL, dismiss_stale_approvals boolean DEFAULT false NOT NULL, ignore_stale_approvals boolean DEFAULT false NOT NULL, require_signed_commits boolean DEFAULT false NOT NULL, protected_file_patterns text, unprotected_file_patterns text, apply_to_admins boolean DEFAULT false NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE protected_branch_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE protected_branch_id_seq OWNED BY protected_branch.id
CREATE TABLE protected_tag ( id bigint NOT NULL, repo_id bigint, name_pattern character varying(255), allowlist_user_i_ds text, allowlist_team_i_ds text, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE protected_tag_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE protected_tag_id_seq OWNED BY protected_tag.id
CREATE TABLE public_key ( id bigint NOT NULL, owner_id bigint NOT NULL, name character varying(255) NOT NULL, fingerprint character varying(255) NOT NULL, content text NOT NULL, mode integer DEFAULT 2 NOT NULL, type integer DEFAULT 1 NOT NULL, login_source_id bigint DEFAULT 0 NOT NULL, created_unix bigint, updated_unix bigint, verified boolean DEFAULT false NOT NULL )
CREATE SEQUENCE public_key_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE public_key_id_seq OWNED BY public_key.id
CREATE TABLE pull_auto_merge ( id bigint NOT NULL, pull_id bigint, doer_id bigint NOT NULL, merge_style character varying(30), message text, delete_branch_after_merge boolean DEFAULT false NOT NULL, created_unix bigint )
CREATE SEQUENCE pull_auto_merge_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE pull_auto_merge_id_seq OWNED BY pull_auto_merge.id
CREATE TABLE pull_request ( id bigint NOT NULL, type integer, status integer, conflicted_files json, commits_ahead integer, commits_behind integer, changed_protected_files json, issue_id bigint, index bigint, head_repo_id bigint, base_repo_id bigint, head_branch character varying(255), base_branch character varying(255), merge_base character varying(64), allow_maintainer_edit boolean DEFAULT false NOT NULL, has_merged boolean, merged_commit_id character varying(64), merger_id bigint, merged_unix bigint, flow integer DEFAULT 0 NOT NULL )
CREATE SEQUENCE pull_request_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE pull_request_id_seq OWNED BY pull_request.id
CREATE TABLE push_mirror ( id bigint NOT NULL, repo_id bigint, remote_name character varying(255), remote_address character varying(2048), branch_filter character varying(2048), public_key character varying(100), private_key bytea, sync_on_commit boolean DEFAULT true NOT NULL, "interval" bigint, created_unix bigint, last_update bigint, last_error text )
CREATE SEQUENCE push_mirror_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE push_mirror_id_seq OWNED BY push_mirror.id
CREATE TABLE quota_group ( name character varying(255) NOT NULL )
CREATE TABLE quota_group_mapping ( id bigint NOT NULL, kind integer NOT NULL, mapped_id bigint NOT NULL, group_name character varying(255) NOT NULL )
CREATE SEQUENCE quota_group_mapping_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE quota_group_mapping_id_seq OWNED BY quota_group_mapping.id
CREATE TABLE quota_group_rule_mapping ( id bigint NOT NULL, group_name character varying(255) NOT NULL, rule_name character varying(255) NOT NULL )
CREATE SEQUENCE quota_group_rule_mapping_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE quota_group_rule_mapping_id_seq OWNED BY quota_group_rule_mapping.id
CREATE TABLE quota_rule ( name character varying(255) NOT NULL, "limit" bigint NOT NULL, subjects text )
CREATE TABLE reaction ( id bigint NOT NULL, type character varying(255) NOT NULL, issue_id bigint NOT NULL, comment_id bigint, user_id bigint NOT NULL, original_author_id bigint DEFAULT 0 NOT NULL, original_author character varying(255), created_unix bigint )
CREATE SEQUENCE reaction_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE reaction_id_seq OWNED BY reaction.id
CREATE TABLE release ( id bigint NOT NULL, repo_id bigint, publisher_id bigint, tag_name character varying(255), original_author character varying(255), original_author_id bigint, lower_tag_name character varying(255), target character varying(255), title character varying(255), sha1 character varying(64), hide_archive_links boolean DEFAULT false NOT NULL, num_commits bigint, note text, is_draft boolean DEFAULT false NOT NULL, is_prerelease boolean DEFAULT false NOT NULL, is_tag boolean DEFAULT false NOT NULL, created_unix bigint )
CREATE SEQUENCE release_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE release_id_seq OWNED BY release.id
CREATE TABLE renamed_branch ( id bigint NOT NULL, repo_id bigint NOT NULL, "from" character varying(255), "to" character varying(255), created_unix bigint )
CREATE SEQUENCE renamed_branch_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE renamed_branch_id_seq OWNED BY renamed_branch.id
CREATE TABLE repo_archive_download_count ( id bigint NOT NULL, repo_id bigint, release_id bigint, type integer, count bigint )
CREATE SEQUENCE repo_archive_download_count_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repo_archive_download_count_id_seq OWNED BY repo_archive_download_count.id
CREATE TABLE repo_archiver ( id bigint NOT NULL, repo_id bigint, type integer, status integer, commit_id character varying(64), created_unix bigint NOT NULL )
CREATE SEQUENCE repo_archiver_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repo_archiver_id_seq OWNED BY repo_archiver.id
CREATE TABLE repo_indexer_status ( id bigint NOT NULL, repo_id bigint, commit_sha character varying(64), indexer_type integer DEFAULT 0 NOT NULL )
CREATE SEQUENCE repo_indexer_status_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repo_indexer_status_id_seq OWNED BY repo_indexer_status.id
CREATE TABLE repo_redirect ( id bigint NOT NULL, owner_id bigint, lower_name character varying(255) NOT NULL, redirect_repo_id bigint )
CREATE SEQUENCE repo_redirect_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repo_redirect_id_seq OWNED BY repo_redirect.id
CREATE TABLE repo_topic ( repo_id bigint NOT NULL, topic_id bigint NOT NULL )
CREATE TABLE repo_transfer ( id bigint NOT NULL, doer_id bigint, recipient_id bigint, repo_id bigint, team_i_ds text, created_unix bigint NOT NULL, updated_unix bigint NOT NULL )
CREATE SEQUENCE repo_transfer_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repo_transfer_id_seq OWNED BY repo_transfer.id
CREATE TABLE repo_unit ( id bigint NOT NULL, repo_id bigint, type integer, config text, created_unix bigint, default_permissions integer DEFAULT 0 NOT NULL )
CREATE SEQUENCE repo_unit_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repo_unit_id_seq OWNED BY repo_unit.id
CREATE TABLE repository ( id bigint NOT NULL, owner_id bigint, owner_name character varying(255), lower_name character varying(255) NOT NULL, name character varying(255) NOT NULL, description text, website character varying(2048), original_service_type integer, original_url character varying(2048), default_branch character varying(255), wiki_branch character varying(255), num_watches integer, num_stars integer, num_forks integer, num_milestones integer DEFAULT 0 NOT NULL, num_closed_milestones integer DEFAULT 0 NOT NULL, num_projects integer DEFAULT 0 NOT NULL, num_closed_projects integer DEFAULT 0 NOT NULL, is_private boolean, is_empty boolean, is_archived boolean, is_mirror boolean, status integer DEFAULT 0 NOT NULL, is_fork boolean DEFAULT false NOT NULL, fork_id bigint, is_template boolean DEFAULT false NOT NULL, template_id bigint, size bigint DEFAULT 0 NOT NULL, git_size bigint DEFAULT 0 NOT NULL, lfs_size bigint DEFAULT 0 NOT NULL, is_fsck_enabled boolean DEFAULT true NOT NULL, close_issues_via_commit_in_any_branch boolean DEFAULT false NOT NULL, topics json NOT NULL, object_format_name character varying(6) DEFAULT 'sha1'::character varying NOT NULL, trust_model integer, avatar character varying(64), created_unix bigint, updated_unix bigint, archived_unix bigint DEFAULT 0 )
CREATE SEQUENCE repository_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE repository_id_seq OWNED BY repository.id
CREATE TABLE review ( id bigint NOT NULL, type integer, reviewer_id bigint, reviewer_team_id bigint DEFAULT 0 NOT NULL, original_author character varying(255), original_author_id bigint, issue_id bigint, content text, official boolean DEFAULT false NOT NULL, commit_id character varying(64), stale boolean DEFAULT false NOT NULL, dismissed boolean DEFAULT false NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE review_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE review_id_seq OWNED BY review.id
CREATE TABLE review_state ( id bigint NOT NULL, user_id bigint NOT NULL, pull_id bigint DEFAULT 0 NOT NULL, commit_sha character varying(64) NOT NULL, updated_files json NOT NULL, updated_unix bigint )
CREATE SEQUENCE review_state_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE review_state_id_seq OWNED BY review_state.id
CREATE TABLE secret ( id bigint NOT NULL, owner_id bigint NOT NULL, repo_id bigint DEFAULT 0 NOT NULL, name character varying(255) NOT NULL, data bytea, created_unix bigint NOT NULL )
CREATE SEQUENCE secret_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE secret_id_seq OWNED BY secret.id
CREATE TABLE session ( key character(16) NOT NULL, data bytea, expiry bigint )
CREATE TABLE star ( id bigint NOT NULL, uid bigint, repo_id bigint, created_unix bigint )
CREATE SEQUENCE star_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE star_id_seq OWNED BY star.id
CREATE TABLE stopwatch ( id bigint NOT NULL, issue_id bigint, user_id bigint, created_unix bigint )
CREATE SEQUENCE stopwatch_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE stopwatch_id_seq OWNED BY stopwatch.id
CREATE TABLE system_setting ( id bigint NOT NULL, setting_key character varying(255), setting_value text, version integer, created bigint, updated bigint )
CREATE SEQUENCE system_setting_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE system_setting_id_seq OWNED BY system_setting.id
CREATE TABLE task ( id bigint NOT NULL, doer_id bigint, owner_id bigint, repo_id bigint, type integer, status integer, start_time bigint, end_time bigint, payload_content text, message text, created bigint )
CREATE SEQUENCE task_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE task_id_seq OWNED BY task.id
CREATE TABLE team ( id bigint NOT NULL, org_id bigint, lower_name character varying(255), name character varying(255), description character varying(255), authorize integer, num_repos integer, num_members integer, includes_all_repositories boolean DEFAULT false NOT NULL, can_create_org_repo boolean DEFAULT false NOT NULL )
CREATE SEQUENCE team_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE team_id_seq OWNED BY team.id
CREATE TABLE team_invite ( id bigint NOT NULL, token character varying(255) DEFAULT ''::character varying NOT NULL, inviter_id bigint DEFAULT 0 NOT NULL, org_id bigint DEFAULT 0 NOT NULL, team_id bigint DEFAULT 0 NOT NULL, email character varying(255) DEFAULT ''::character varying NOT NULL, invited_id bigint, created_unix bigint, updated_unix bigint, expiry_unix bigint )
CREATE SEQUENCE team_invite_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE team_invite_id_seq OWNED BY team_invite.id
CREATE TABLE team_repo ( id bigint NOT NULL, org_id bigint, team_id bigint, repo_id bigint )
CREATE SEQUENCE team_repo_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE team_repo_id_seq OWNED BY team_repo.id
CREATE TABLE team_unit ( id bigint NOT NULL, org_id bigint, team_id bigint, type integer, access_mode integer )
CREATE SEQUENCE team_unit_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE team_unit_id_seq OWNED BY team_unit.id
CREATE TABLE team_user ( id bigint NOT NULL, org_id bigint, team_id bigint, uid bigint )
CREATE SEQUENCE team_user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE team_user_id_seq OWNED BY team_user.id
CREATE TABLE topic ( id bigint NOT NULL, name character varying(50), repo_count integer, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE topic_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE topic_id_seq OWNED BY topic.id
CREATE TABLE tracked_time ( id bigint NOT NULL, issue_id bigint, user_id bigint, created_unix bigint, "time" bigint NOT NULL, deleted boolean DEFAULT false NOT NULL )
CREATE SEQUENCE tracked_time_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE tracked_time_id_seq OWNED BY tracked_time.id
CREATE TABLE two_factor ( id bigint NOT NULL, uid bigint, secret bytea, scratch_salt character varying(255), scratch_hash character varying(255), last_used_passcode character varying(10), created_unix bigint, updated_unix bigint )
CREATE SEQUENCE two_factor_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE two_factor_id_seq OWNED BY two_factor.id
CREATE TABLE upload ( id bigint NOT NULL, uuid uuid, name character varying(255) )
CREATE SEQUENCE upload_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE upload_id_seq OWNED BY upload.id
CREATE TABLE "user" ( id bigint NOT NULL, lower_name character varying(255) NOT NULL, name character varying(255) NOT NULL, full_name character varying(255), email character varying(255) NOT NULL, keep_email_private boolean, email_notifications_preference character varying(20) DEFAULT 'enabled'::character varying NOT NULL, passwd character varying(255) NOT NULL, passwd_hash_algo character varying(255) DEFAULT 'argon2'::character varying NOT NULL, must_change_password boolean DEFAULT false NOT NULL, login_type integer, login_source bigint DEFAULT 0 NOT NULL, login_name character varying(255), type integer, location character varying(255), website character varying(255), pronouns character varying(255), rands character varying(32), salt character varying(32), language character varying(5), description character varying(255), created_unix bigint, updated_unix bigint, last_login_unix bigint, last_repo_visibility boolean, max_repo_creation integer DEFAULT '-1'::integer NOT NULL, is_active boolean, is_admin boolean, is_restricted boolean DEFAULT false NOT NULL, allow_git_hook boolean, allow_import_local boolean, allow_create_organization boolean DEFAULT true, prohibit_login boolean DEFAULT false NOT NULL, avatar character varying(2048) NOT NULL, avatar_email character varying(255) NOT NULL, use_custom_avatar boolean, num_followers integer, num_following integer DEFAULT 0 NOT NULL, num_stars integer, num_repos integer, num_teams integer, num_members integer, visibility integer DEFAULT 0 NOT NULL, repo_admin_change_team_access boolean DEFAULT false NOT NULL, diff_view_style character varying(255) DEFAULT ''::character varying NOT NULL, theme character varying(255) DEFAULT ''::character varying NOT NULL, keep_activity_private boolean DEFAULT false NOT NULL, keep_pronouns_private boolean DEFAULT false NOT NULL, enable_repo_unit_hints boolean DEFAULT true NOT NULL )
CREATE TABLE user_badge ( id bigint NOT NULL, badge_id bigint, user_id bigint )
CREATE SEQUENCE user_badge_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE user_badge_id_seq OWNED BY user_badge.id
CREATE SEQUENCE user_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE user_id_seq OWNED BY "user".id
CREATE TABLE user_open_id ( id bigint NOT NULL, uid bigint NOT NULL, uri character varying(255) NOT NULL, show boolean DEFAULT false )
CREATE SEQUENCE user_open_id_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE user_open_id_id_seq OWNED BY user_open_id.id
CREATE TABLE user_redirect ( id bigint NOT NULL, lower_name character varying(255) NOT NULL, redirect_user_id bigint, created_unix bigint DEFAULT 0 NOT NULL )
CREATE SEQUENCE user_redirect_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE user_redirect_id_seq OWNED BY user_redirect.id
CREATE TABLE user_setting ( id bigint NOT NULL, user_id bigint, setting_key character varying(255), setting_value text )
CREATE SEQUENCE user_setting_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE user_setting_id_seq OWNED BY user_setting.id
CREATE TABLE version ( id bigint NOT NULL, version bigint )
CREATE SEQUENCE version_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE version_id_seq OWNED BY version.id
CREATE TABLE watch ( id bigint NOT NULL, user_id bigint, repo_id bigint, source boolean DEFAULT true, watch_selection_issues boolean DEFAULT true, watch_selection_pull_requests boolean DEFAULT true, watch_selection_releases boolean DEFAULT true, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE watch_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE watch_id_seq OWNED BY watch.id
CREATE TABLE webauthn_credential ( id bigint NOT NULL, name character varying(255), lower_name character varying(255), user_id bigint, credential_id bytea, public_key bytea, attestation_type character varying(255), aaguid bytea, sign_count bigint, clone_warning boolean, backup_eligible boolean DEFAULT false NOT NULL, backup_state boolean DEFAULT false NOT NULL, legacy boolean DEFAULT true NOT NULL, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE webauthn_credential_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE webauthn_credential_id_seq OWNED BY webauthn_credential.id
CREATE TABLE webhook ( id bigint NOT NULL, repo_id bigint, owner_id bigint, is_system_webhook boolean, url text, http_method character varying(255), content_type integer, secret text, events text, is_active boolean, type character varying(16), meta text, last_status integer, header_authorization_encrypted bytea, created_unix bigint, updated_unix bigint )
CREATE SEQUENCE webhook_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE webhook_id_seq OWNED BY webhook.id
ALTER TABLE ONLY abuse_report ALTER COLUMN id SET DEFAULT nextval('abuse_report_id_seq'::regclass)
ALTER TABLE ONLY abuse_report_shadow_copy ALTER COLUMN id SET DEFAULT nextval('abuse_report_shadow_copy_id_seq'::regclass)
ALTER TABLE ONLY access ALTER COLUMN id SET DEFAULT nextval('access_id_seq'::regclass)
ALTER TABLE ONLY access_token ALTER COLUMN id SET DEFAULT nextval('access_token_id_seq'::regclass)
ALTER TABLE ONLY access_token_resource_repo ALTER COLUMN id SET DEFAULT nextval('access_token_resource_repo_id_seq'::regclass)
ALTER TABLE ONLY action ALTER COLUMN id SET DEFAULT nextval('action_id_seq'::regclass)
ALTER TABLE ONLY action_artifact ALTER COLUMN id SET DEFAULT nextval('action_artifact_id_seq'::regclass)
ALTER TABLE ONLY action_run ALTER COLUMN id SET DEFAULT nextval('action_run_id_seq'::regclass)
ALTER TABLE ONLY action_run_job ALTER COLUMN id SET DEFAULT nextval('action_run_job_id_seq'::regclass)
ALTER TABLE ONLY action_runner ALTER COLUMN id SET DEFAULT nextval('action_runner_id_seq'::regclass)
ALTER TABLE ONLY action_runner_token ALTER COLUMN id SET DEFAULT nextval('action_runner_token_id_seq'::regclass)
ALTER TABLE ONLY action_schedule ALTER COLUMN id SET DEFAULT nextval('action_schedule_id_seq'::regclass)
ALTER TABLE ONLY action_schedule_spec ALTER COLUMN id SET DEFAULT nextval('action_schedule_spec_id_seq'::regclass)
ALTER TABLE ONLY action_task ALTER COLUMN id SET DEFAULT nextval('action_task_id_seq'::regclass)
ALTER TABLE ONLY action_task_output ALTER COLUMN id SET DEFAULT nextval('action_task_output_id_seq'::regclass)
ALTER TABLE ONLY action_task_step ALTER COLUMN id SET DEFAULT nextval('action_task_step_id_seq'::regclass)
ALTER TABLE ONLY action_task_step_summary ALTER COLUMN id SET DEFAULT nextval('action_task_step_summary_id_seq'::regclass)
ALTER TABLE ONLY action_tasks_version ALTER COLUMN id SET DEFAULT nextval('action_tasks_version_id_seq'::regclass)
ALTER TABLE ONLY action_user ALTER COLUMN id SET DEFAULT nextval('action_user_id_seq'::regclass)
ALTER TABLE ONLY action_variable ALTER COLUMN id SET DEFAULT nextval('action_variable_id_seq'::regclass)
ALTER TABLE ONLY attachment ALTER COLUMN id SET DEFAULT nextval('attachment_id_seq'::regclass)
ALTER TABLE ONLY authorized_integ_resource_repo ALTER COLUMN id SET DEFAULT nextval('authorized_integ_resource_repo_id_seq'::regclass)
ALTER TABLE ONLY authorized_integration ALTER COLUMN id SET DEFAULT nextval('authorized_integration_id_seq'::regclass)
ALTER TABLE ONLY badge ALTER COLUMN id SET DEFAULT nextval('badge_id_seq'::regclass)
ALTER TABLE ONLY branch ALTER COLUMN id SET DEFAULT nextval('branch_id_seq'::regclass)
ALTER TABLE ONLY collaboration ALTER COLUMN id SET DEFAULT nextval('collaboration_id_seq'::regclass)
ALTER TABLE ONLY comment ALTER COLUMN id SET DEFAULT nextval('comment_id_seq'::regclass)
ALTER TABLE ONLY commit_status ALTER COLUMN id SET DEFAULT nextval('commit_status_id_seq'::regclass)
ALTER TABLE ONLY commit_status_index ALTER COLUMN id SET DEFAULT nextval('commit_status_index_id_seq'::regclass)
ALTER TABLE ONLY commit_status_summary ALTER COLUMN id SET DEFAULT nextval('commit_status_summary_id_seq'::regclass)
ALTER TABLE ONLY dbfs_data ALTER COLUMN id SET DEFAULT nextval('dbfs_data_id_seq'::regclass)
ALTER TABLE ONLY dbfs_meta ALTER COLUMN id SET DEFAULT nextval('dbfs_meta_id_seq'::regclass)
ALTER TABLE ONLY deploy_key ALTER COLUMN id SET DEFAULT nextval('deploy_key_id_seq'::regclass)
ALTER TABLE ONLY email_address ALTER COLUMN id SET DEFAULT nextval('email_address_id_seq'::regclass)
ALTER TABLE ONLY federated_user ALTER COLUMN id SET DEFAULT nextval('federated_user_id_seq'::regclass)
ALTER TABLE ONLY federated_user_activity ALTER COLUMN id SET DEFAULT nextval('federated_user_activity_id_seq'::regclass)
ALTER TABLE ONLY federated_user_follower ALTER COLUMN id SET DEFAULT nextval('federated_user_follower_id_seq'::regclass)
ALTER TABLE ONLY federation_host ALTER COLUMN id SET DEFAULT nextval('federation_host_id_seq'::regclass)
ALTER TABLE ONLY follow ALTER COLUMN id SET DEFAULT nextval('follow_id_seq'::regclass)
ALTER TABLE ONLY following_repo ALTER COLUMN id SET DEFAULT nextval('following_repo_id_seq'::regclass)
ALTER TABLE ONLY forgejo_auth_token ALTER COLUMN id SET DEFAULT nextval('forgejo_auth_token_id_seq'::regclass)
ALTER TABLE ONLY forgejo_blocked_user ALTER COLUMN id SET DEFAULT nextval('forgejo_blocked_user_id_seq'::regclass)
ALTER TABLE ONLY forgejo_repo_flag ALTER COLUMN id SET DEFAULT nextval('forgejo_repo_flag_id_seq'::regclass)
ALTER TABLE ONLY forgejo_version ALTER COLUMN id SET DEFAULT nextval('forgejo_version_id_seq'::regclass)
ALTER TABLE ONLY gpg_key ALTER COLUMN id SET DEFAULT nextval('gpg_key_id_seq'::regclass)
ALTER TABLE ONLY hook_task ALTER COLUMN id SET DEFAULT nextval('hook_task_id_seq'::regclass)
ALTER TABLE ONLY issue ALTER COLUMN id SET DEFAULT nextval('issue_id_seq'::regclass)
ALTER TABLE ONLY issue_assignees ALTER COLUMN id SET DEFAULT nextval('issue_assignees_id_seq'::regclass)
ALTER TABLE ONLY issue_content_history ALTER COLUMN id SET DEFAULT nextval('issue_content_history_id_seq'::regclass)
ALTER TABLE ONLY issue_dependency ALTER COLUMN id SET DEFAULT nextval('issue_dependency_id_seq'::regclass)
ALTER TABLE ONLY issue_label ALTER COLUMN id SET DEFAULT nextval('issue_label_id_seq'::regclass)
ALTER TABLE ONLY issue_user ALTER COLUMN id SET DEFAULT nextval('issue_user_id_seq'::regclass)
ALTER TABLE ONLY issue_watch ALTER COLUMN id SET DEFAULT nextval('issue_watch_id_seq'::regclass)
ALTER TABLE ONLY label ALTER COLUMN id SET DEFAULT nextval('label_id_seq'::regclass)
ALTER TABLE ONLY language_stat ALTER COLUMN id SET DEFAULT nextval('language_stat_id_seq'::regclass)
ALTER TABLE ONLY lfs_lock ALTER COLUMN id SET DEFAULT nextval('lfs_lock_id_seq'::regclass)
ALTER TABLE ONLY lfs_meta_object ALTER COLUMN id SET DEFAULT nextval('lfs_meta_object_id_seq'::regclass)
ALTER TABLE ONLY login_source ALTER COLUMN id SET DEFAULT nextval('login_source_id_seq'::regclass)
ALTER TABLE ONLY milestone ALTER COLUMN id SET DEFAULT nextval('milestone_id_seq'::regclass)
ALTER TABLE ONLY mirror ALTER COLUMN id SET DEFAULT nextval('mirror_id_seq'::regclass)
ALTER TABLE ONLY notice ALTER COLUMN id SET DEFAULT nextval('notice_id_seq'::regclass)
ALTER TABLE ONLY notification ALTER COLUMN id SET DEFAULT nextval('notification_id_seq'::regclass)
ALTER TABLE ONLY oauth2_application ALTER COLUMN id SET DEFAULT nextval('oauth2_application_id_seq'::regclass)
ALTER TABLE ONLY oauth2_authorization_code ALTER COLUMN id SET DEFAULT nextval('oauth2_authorization_code_id_seq'::regclass)
ALTER TABLE ONLY oauth2_grant ALTER COLUMN id SET DEFAULT nextval('oauth2_grant_id_seq'::regclass)
ALTER TABLE ONLY org_user ALTER COLUMN id SET DEFAULT nextval('org_user_id_seq'::regclass)
ALTER TABLE ONLY package ALTER COLUMN id SET DEFAULT nextval('package_id_seq'::regclass)
ALTER TABLE ONLY package_blob ALTER COLUMN id SET DEFAULT nextval('package_blob_id_seq'::regclass)
ALTER TABLE ONLY package_cleanup_rule ALTER COLUMN id SET DEFAULT nextval('package_cleanup_rule_id_seq'::regclass)
ALTER TABLE ONLY package_file ALTER COLUMN id SET DEFAULT nextval('package_file_id_seq'::regclass)
ALTER TABLE ONLY package_property ALTER COLUMN id SET DEFAULT nextval('package_property_id_seq'::regclass)
ALTER TABLE ONLY package_version ALTER COLUMN id SET DEFAULT nextval('package_version_id_seq'::regclass)
ALTER TABLE ONLY project ALTER COLUMN id SET DEFAULT nextval('project_id_seq'::regclass)
ALTER TABLE ONLY project_board ALTER COLUMN id SET DEFAULT nextval('project_board_id_seq'::regclass)
ALTER TABLE ONLY project_issue ALTER COLUMN id SET DEFAULT nextval('project_issue_id_seq'::regclass)
ALTER TABLE ONLY protected_branch ALTER COLUMN id SET DEFAULT nextval('protected_branch_id_seq'::regclass)
ALTER TABLE ONLY protected_tag ALTER COLUMN id SET DEFAULT nextval('protected_tag_id_seq'::regclass)
ALTER TABLE ONLY public_key ALTER COLUMN id SET DEFAULT nextval('public_key_id_seq'::regclass)
ALTER TABLE ONLY pull_auto_merge ALTER COLUMN id SET DEFAULT nextval('pull_auto_merge_id_seq'::regclass)
ALTER TABLE ONLY pull_request ALTER COLUMN id SET DEFAULT nextval('pull_request_id_seq'::regclass)
ALTER TABLE ONLY push_mirror ALTER COLUMN id SET DEFAULT nextval('push_mirror_id_seq'::regclass)
ALTER TABLE ONLY quota_group_mapping ALTER COLUMN id SET DEFAULT nextval('quota_group_mapping_id_seq'::regclass)
ALTER TABLE ONLY quota_group_rule_mapping ALTER COLUMN id SET DEFAULT nextval('quota_group_rule_mapping_id_seq'::regclass)
ALTER TABLE ONLY reaction ALTER COLUMN id SET DEFAULT nextval('reaction_id_seq'::regclass)
ALTER TABLE ONLY release ALTER COLUMN id SET DEFAULT nextval('release_id_seq'::regclass)
ALTER TABLE ONLY renamed_branch ALTER COLUMN id SET DEFAULT nextval('renamed_branch_id_seq'::regclass)
ALTER TABLE ONLY repo_archive_download_count ALTER COLUMN id SET DEFAULT nextval('repo_archive_download_count_id_seq'::regclass)
ALTER TABLE ONLY repo_archiver ALTER COLUMN id SET DEFAULT nextval('repo_archiver_id_seq'::regclass)
ALTER TABLE ONLY repo_indexer_status ALTER COLUMN id SET DEFAULT nextval('repo_indexer_status_id_seq'::regclass)
ALTER TABLE ONLY repo_redirect ALTER COLUMN id SET DEFAULT nextval('repo_redirect_id_seq'::regclass)
ALTER TABLE ONLY repo_transfer ALTER COLUMN id SET DEFAULT nextval('repo_transfer_id_seq'::regclass)
ALTER TABLE ONLY repo_unit ALTER COLUMN id SET DEFAULT nextval('repo_unit_id_seq'::regclass)
ALTER TABLE ONLY repository ALTER COLUMN id SET DEFAULT nextval('repository_id_seq'::regclass)
ALTER TABLE ONLY review ALTER COLUMN id SET DEFAULT nextval('review_id_seq'::regclass)
ALTER TABLE ONLY review_state ALTER COLUMN id SET DEFAULT nextval('review_state_id_seq'::regclass)
ALTER TABLE ONLY secret ALTER COLUMN id SET DEFAULT nextval('secret_id_seq'::regclass)
ALTER TABLE ONLY star ALTER COLUMN id SET DEFAULT nextval('star_id_seq'::regclass)
ALTER TABLE ONLY stopwatch ALTER COLUMN id SET DEFAULT nextval('stopwatch_id_seq'::regclass)
ALTER TABLE ONLY system_setting ALTER COLUMN id SET DEFAULT nextval('system_setting_id_seq'::regclass)
ALTER TABLE ONLY task ALTER COLUMN id SET DEFAULT nextval('task_id_seq'::regclass)
ALTER TABLE ONLY team ALTER COLUMN id SET DEFAULT nextval('team_id_seq'::regclass)
ALTER TABLE ONLY team_invite ALTER COLUMN id SET DEFAULT nextval('team_invite_id_seq'::regclass)
ALTER TABLE ONLY team_repo ALTER COLUMN id SET DEFAULT nextval('team_repo_id_seq'::regclass)
ALTER TABLE ONLY team_unit ALTER COLUMN id SET DEFAULT nextval('team_unit_id_seq'::regclass)
ALTER TABLE ONLY team_user ALTER COLUMN id SET DEFAULT nextval('team_user_id_seq'::regclass)
ALTER TABLE ONLY topic ALTER COLUMN id SET DEFAULT nextval('topic_id_seq'::regclass)
ALTER TABLE ONLY tracked_time ALTER COLUMN id SET DEFAULT nextval('tracked_time_id_seq'::regclass)
ALTER TABLE ONLY two_factor ALTER COLUMN id SET DEFAULT nextval('two_factor_id_seq'::regclass)
ALTER TABLE ONLY upload ALTER COLUMN id SET DEFAULT nextval('upload_id_seq'::regclass)
ALTER TABLE ONLY "user" ALTER COLUMN id SET DEFAULT nextval('user_id_seq'::regclass)
ALTER TABLE ONLY user_badge ALTER COLUMN id SET DEFAULT nextval('user_badge_id_seq'::regclass)
ALTER TABLE ONLY user_open_id ALTER COLUMN id SET DEFAULT nextval('user_open_id_id_seq'::regclass)
ALTER TABLE ONLY user_redirect ALTER COLUMN id SET DEFAULT nextval('user_redirect_id_seq'::regclass)
ALTER TABLE ONLY user_setting ALTER COLUMN id SET DEFAULT nextval('user_setting_id_seq'::regclass)
ALTER TABLE ONLY version ALTER COLUMN id SET DEFAULT nextval('version_id_seq'::regclass)
ALTER TABLE ONLY watch ALTER COLUMN id SET DEFAULT nextval('watch_id_seq'::regclass)
ALTER TABLE ONLY webauthn_credential ALTER COLUMN id SET DEFAULT nextval('webauthn_credential_id_seq'::regclass)
ALTER TABLE ONLY webhook ALTER COLUMN id SET DEFAULT nextval('webhook_id_seq'::regclass)
ALTER TABLE ONLY abuse_report ADD CONSTRAINT abuse_report_pkey PRIMARY KEY (id)
ALTER TABLE ONLY abuse_report_shadow_copy ADD CONSTRAINT abuse_report_shadow_copy_pkey PRIMARY KEY (id)
ALTER TABLE ONLY access ADD CONSTRAINT access_pkey PRIMARY KEY (id)
ALTER TABLE ONLY access_token ADD CONSTRAINT access_token_pkey PRIMARY KEY (id)
ALTER TABLE ONLY access_token_resource_repo ADD CONSTRAINT access_token_resource_repo_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_artifact ADD CONSTRAINT action_artifact_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action ADD CONSTRAINT action_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_run_index ADD CONSTRAINT action_run_index_pkey PRIMARY KEY (group_id)
ALTER TABLE ONLY action_run_job ADD CONSTRAINT action_run_job_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_run ADD CONSTRAINT action_run_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_runner ADD CONSTRAINT action_runner_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_runner_token ADD CONSTRAINT action_runner_token_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_schedule ADD CONSTRAINT action_schedule_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_schedule_spec ADD CONSTRAINT action_schedule_spec_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_task_output ADD CONSTRAINT action_task_output_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_task ADD CONSTRAINT action_task_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_task_step ADD CONSTRAINT action_task_step_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_task_step_summary ADD CONSTRAINT action_task_step_summary_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_tasks_version ADD CONSTRAINT action_tasks_version_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_user ADD CONSTRAINT action_user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY action_variable ADD CONSTRAINT action_variable_pkey PRIMARY KEY (id)
ALTER TABLE ONLY app_state ADD CONSTRAINT app_state_pkey PRIMARY KEY (id)
ALTER TABLE ONLY attachment ADD CONSTRAINT attachment_pkey PRIMARY KEY (id)
ALTER TABLE ONLY authorized_integ_resource_repo ADD CONSTRAINT authorized_integ_resource_repo_pkey PRIMARY KEY (id)
ALTER TABLE ONLY authorized_integration ADD CONSTRAINT authorized_integration_pkey PRIMARY KEY (id)
ALTER TABLE ONLY badge ADD CONSTRAINT badge_pkey PRIMARY KEY (id)
ALTER TABLE ONLY branch ADD CONSTRAINT branch_pkey PRIMARY KEY (id)
ALTER TABLE ONLY collaboration ADD CONSTRAINT collaboration_pkey PRIMARY KEY (id)
ALTER TABLE ONLY comment ADD CONSTRAINT comment_pkey PRIMARY KEY (id)
ALTER TABLE ONLY commit_status_index ADD CONSTRAINT commit_status_index_pkey PRIMARY KEY (id)
ALTER TABLE ONLY commit_status ADD CONSTRAINT commit_status_pkey PRIMARY KEY (id)
ALTER TABLE ONLY commit_status_summary ADD CONSTRAINT commit_status_summary_pkey PRIMARY KEY (id)
ALTER TABLE ONLY dbfs_data ADD CONSTRAINT dbfs_data_pkey PRIMARY KEY (id)
ALTER TABLE ONLY dbfs_meta ADD CONSTRAINT dbfs_meta_pkey PRIMARY KEY (id)
ALTER TABLE ONLY deploy_key ADD CONSTRAINT deploy_key_pkey PRIMARY KEY (id)
ALTER TABLE ONLY email_address ADD CONSTRAINT email_address_pkey PRIMARY KEY (id)
ALTER TABLE ONLY email_hash ADD CONSTRAINT email_hash_pkey PRIMARY KEY (hash)
ALTER TABLE ONLY external_login_user ADD CONSTRAINT external_login_user_pkey PRIMARY KEY (external_id, login_source_id)
ALTER TABLE ONLY federated_user_activity ADD CONSTRAINT federated_user_activity_pkey PRIMARY KEY (id)
ALTER TABLE ONLY federated_user_follower ADD CONSTRAINT federated_user_follower_pkey PRIMARY KEY (id)
ALTER TABLE ONLY federated_user ADD CONSTRAINT federated_user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY federation_host ADD CONSTRAINT federation_host_pkey PRIMARY KEY (id)
ALTER TABLE ONLY follow ADD CONSTRAINT follow_pkey PRIMARY KEY (id)
ALTER TABLE ONLY following_repo ADD CONSTRAINT following_repo_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgejo_auth_token ADD CONSTRAINT forgejo_auth_token_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgejo_blocked_user ADD CONSTRAINT forgejo_blocked_user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgejo_migration ADD CONSTRAINT forgejo_migration_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgejo_repo_flag ADD CONSTRAINT forgejo_repo_flag_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgejo_version ADD CONSTRAINT forgejo_version_pkey PRIMARY KEY (id)
ALTER TABLE ONLY gpg_key_import ADD CONSTRAINT gpg_key_import_pkey PRIMARY KEY (key_id)
ALTER TABLE ONLY gpg_key ADD CONSTRAINT gpg_key_pkey PRIMARY KEY (id)
ALTER TABLE ONLY hook_task ADD CONSTRAINT hook_task_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue_assignees ADD CONSTRAINT issue_assignees_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue_content_history ADD CONSTRAINT issue_content_history_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue_dependency ADD CONSTRAINT issue_dependency_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue_index ADD CONSTRAINT issue_index_pkey PRIMARY KEY (group_id)
ALTER TABLE ONLY issue_label ADD CONSTRAINT issue_label_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue ADD CONSTRAINT issue_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue_user ADD CONSTRAINT issue_user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY issue_watch ADD CONSTRAINT issue_watch_pkey PRIMARY KEY (id)
ALTER TABLE ONLY label ADD CONSTRAINT label_pkey PRIMARY KEY (id)
ALTER TABLE ONLY language_stat ADD CONSTRAINT language_stat_pkey PRIMARY KEY (id)
ALTER TABLE ONLY lfs_lock ADD CONSTRAINT lfs_lock_pkey PRIMARY KEY (id)
ALTER TABLE ONLY lfs_meta_object ADD CONSTRAINT lfs_meta_object_pkey PRIMARY KEY (id)
ALTER TABLE ONLY login_source ADD CONSTRAINT login_source_pkey PRIMARY KEY (id)
ALTER TABLE ONLY milestone ADD CONSTRAINT milestone_pkey PRIMARY KEY (id)
ALTER TABLE ONLY mirror ADD CONSTRAINT mirror_pkey PRIMARY KEY (id)
ALTER TABLE ONLY notice ADD CONSTRAINT notice_pkey PRIMARY KEY (id)
ALTER TABLE ONLY notification ADD CONSTRAINT notification_pkey PRIMARY KEY (id)
ALTER TABLE ONLY oauth2_application ADD CONSTRAINT oauth2_application_pkey PRIMARY KEY (id)
ALTER TABLE ONLY oauth2_authorization_code ADD CONSTRAINT oauth2_authorization_code_pkey PRIMARY KEY (id)
ALTER TABLE ONLY oauth2_grant ADD CONSTRAINT oauth2_grant_pkey PRIMARY KEY (id)
ALTER TABLE ONLY org_user ADD CONSTRAINT org_user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package_blob ADD CONSTRAINT package_blob_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package_blob_upload ADD CONSTRAINT package_blob_upload_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package_cleanup_rule ADD CONSTRAINT package_cleanup_rule_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package_file ADD CONSTRAINT package_file_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package ADD CONSTRAINT package_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package_property ADD CONSTRAINT package_property_pkey PRIMARY KEY (id)
ALTER TABLE ONLY package_version ADD CONSTRAINT package_version_pkey PRIMARY KEY (id)
ALTER TABLE ONLY project_board ADD CONSTRAINT project_board_pkey PRIMARY KEY (id)
ALTER TABLE ONLY project_issue ADD CONSTRAINT project_issue_pkey PRIMARY KEY (id)
ALTER TABLE ONLY project ADD CONSTRAINT project_pkey PRIMARY KEY (id)
ALTER TABLE ONLY protected_branch ADD CONSTRAINT protected_branch_pkey PRIMARY KEY (id)
ALTER TABLE ONLY protected_tag ADD CONSTRAINT protected_tag_pkey PRIMARY KEY (id)
ALTER TABLE ONLY public_key ADD CONSTRAINT public_key_pkey PRIMARY KEY (id)
ALTER TABLE ONLY pull_auto_merge ADD CONSTRAINT pull_auto_merge_pkey PRIMARY KEY (id)
ALTER TABLE ONLY pull_request ADD CONSTRAINT pull_request_pkey PRIMARY KEY (id)
ALTER TABLE ONLY push_mirror ADD CONSTRAINT push_mirror_pkey PRIMARY KEY (id)
ALTER TABLE ONLY quota_group_mapping ADD CONSTRAINT quota_group_mapping_pkey PRIMARY KEY (id)
ALTER TABLE ONLY quota_group ADD CONSTRAINT quota_group_pkey PRIMARY KEY (name)
ALTER TABLE ONLY quota_group_rule_mapping ADD CONSTRAINT quota_group_rule_mapping_pkey PRIMARY KEY (id)
ALTER TABLE ONLY quota_rule ADD CONSTRAINT quota_rule_pkey PRIMARY KEY (name)
ALTER TABLE ONLY reaction ADD CONSTRAINT reaction_pkey PRIMARY KEY (id)
ALTER TABLE ONLY release ADD CONSTRAINT release_pkey PRIMARY KEY (id)
ALTER TABLE ONLY renamed_branch ADD CONSTRAINT renamed_branch_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repo_archive_download_count ADD CONSTRAINT repo_archive_download_count_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repo_archiver ADD CONSTRAINT repo_archiver_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repo_indexer_status ADD CONSTRAINT repo_indexer_status_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repo_redirect ADD CONSTRAINT repo_redirect_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repo_topic ADD CONSTRAINT repo_topic_pkey PRIMARY KEY (repo_id, topic_id)
ALTER TABLE ONLY repo_transfer ADD CONSTRAINT repo_transfer_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repo_unit ADD CONSTRAINT repo_unit_pkey PRIMARY KEY (id)
ALTER TABLE ONLY repository ADD CONSTRAINT repository_pkey PRIMARY KEY (id)
ALTER TABLE ONLY review ADD CONSTRAINT review_pkey PRIMARY KEY (id)
ALTER TABLE ONLY review_state ADD CONSTRAINT review_state_pkey PRIMARY KEY (id)
ALTER TABLE ONLY secret ADD CONSTRAINT secret_pkey PRIMARY KEY (id)
ALTER TABLE ONLY session ADD CONSTRAINT session_pkey PRIMARY KEY (key)
ALTER TABLE ONLY star ADD CONSTRAINT star_pkey PRIMARY KEY (id)
ALTER TABLE ONLY stopwatch ADD CONSTRAINT stopwatch_pkey PRIMARY KEY (id)
ALTER TABLE ONLY system_setting ADD CONSTRAINT system_setting_pkey PRIMARY KEY (id)
ALTER TABLE ONLY task ADD CONSTRAINT task_pkey PRIMARY KEY (id)
ALTER TABLE ONLY team_invite ADD CONSTRAINT team_invite_pkey PRIMARY KEY (id)
ALTER TABLE ONLY team ADD CONSTRAINT team_pkey PRIMARY KEY (id)
ALTER TABLE ONLY team_repo ADD CONSTRAINT team_repo_pkey PRIMARY KEY (id)
ALTER TABLE ONLY team_unit ADD CONSTRAINT team_unit_pkey PRIMARY KEY (id)
ALTER TABLE ONLY team_user ADD CONSTRAINT team_user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY topic ADD CONSTRAINT topic_pkey PRIMARY KEY (id)
ALTER TABLE ONLY tracked_time ADD CONSTRAINT tracked_time_pkey PRIMARY KEY (id)
ALTER TABLE ONLY two_factor ADD CONSTRAINT two_factor_pkey PRIMARY KEY (id)
ALTER TABLE ONLY upload ADD CONSTRAINT upload_pkey PRIMARY KEY (id)
ALTER TABLE ONLY user_badge ADD CONSTRAINT user_badge_pkey PRIMARY KEY (id)
ALTER TABLE ONLY user_open_id ADD CONSTRAINT user_open_id_pkey PRIMARY KEY (id)
ALTER TABLE ONLY "user" ADD CONSTRAINT user_pkey PRIMARY KEY (id)
ALTER TABLE ONLY user_redirect ADD CONSTRAINT user_redirect_pkey PRIMARY KEY (id)
ALTER TABLE ONLY user_setting ADD CONSTRAINT user_setting_pkey PRIMARY KEY (id)
ALTER TABLE ONLY version ADD CONSTRAINT version_pkey PRIMARY KEY (id)
ALTER TABLE ONLY watch ADD CONSTRAINT watch_pkey PRIMARY KEY (id)
ALTER TABLE ONLY webauthn_credential ADD CONSTRAINT webauthn_credential_pkey PRIMARY KEY (id)
ALTER TABLE ONLY webhook ADD CONSTRAINT webhook_pkey PRIMARY KEY (id)
CREATE INDEX "IDX_abuse_report_category" ON abuse_report USING btree (category)
CREATE INDEX "IDX_abuse_report_content_type" ON abuse_report USING btree (content_type)
CREATE INDEX "IDX_abuse_report_status" ON abuse_report USING btree (status)
CREATE INDEX "IDX_access_repo_id_fkey" ON access USING btree (repo_id)
CREATE INDEX "IDX_access_token_created_unix" ON access_token USING btree (created_unix)
CREATE INDEX "IDX_access_token_resource_repo_repo_id_fkey" ON access_token_resource_repo USING btree (repo_id)
CREATE INDEX "IDX_access_token_resource_repo_token_id_fkey" ON access_token_resource_repo USING btree (token_id)
CREATE INDEX "IDX_access_token_token_last_eight" ON access_token USING btree (token_last_eight)
CREATE INDEX "IDX_access_token_uid" ON access_token USING btree (uid)
CREATE INDEX "IDX_access_token_updated_unix" ON access_token USING btree (updated_unix)
CREATE INDEX "IDX_access_user_id_fkey" ON access USING btree (user_id)
CREATE INDEX "IDX_action_artifact_artifact_name" ON action_artifact USING btree (artifact_name)
CREATE INDEX "IDX_action_artifact_artifact_path" ON action_artifact USING btree (artifact_path)
CREATE INDEX "IDX_action_artifact_expired_unix" ON action_artifact USING btree (expired_unix)
CREATE INDEX "IDX_action_artifact_repo_id" ON action_artifact USING btree (repo_id)
CREATE INDEX "IDX_action_artifact_run_id" ON action_artifact USING btree (run_id)
CREATE INDEX "IDX_action_artifact_status" ON action_artifact USING btree (status)
CREATE INDEX "IDX_action_artifact_updated_unix" ON action_artifact USING btree (updated_unix)
CREATE INDEX "IDX_action_au_r_c_u" ON action USING btree (act_user_id, repo_id, created_unix, user_id)
CREATE INDEX "IDX_action_comment_id" ON action USING btree (comment_id)
CREATE INDEX "IDX_action_created_unix" ON action USING btree (created_unix)
CREATE INDEX "IDX_action_repo_id_created_unix" ON action USING btree (repo_id, created_unix)
CREATE INDEX "IDX_action_repo_id_op_type" ON action USING btree (repo_id, op_type)
CREATE INDEX "IDX_action_run_approved_by" ON action_run USING btree (approved_by)
CREATE INDEX "IDX_action_run_concurrency" ON action_run USING btree (repo_id, concurrency_group)
CREATE INDEX "IDX_action_run_index" ON action_run USING btree (index)
CREATE INDEX "IDX_action_run_index_max_index" ON action_run_index USING btree (max_index)
CREATE INDEX "IDX_action_run_job_commit_sha" ON action_run_job USING btree (commit_sha)
CREATE INDEX "IDX_action_run_job_owner_id" ON action_run_job USING btree (owner_id)
CREATE INDEX "IDX_action_run_job_repo_id" ON action_run_job USING btree (repo_id)
CREATE INDEX "IDX_action_run_job_run_id" ON action_run_job USING btree (run_id)
CREATE INDEX "IDX_action_run_job_status" ON action_run_job USING btree (status)
CREATE INDEX "IDX_action_run_job_updated" ON action_run_job USING btree (updated)
CREATE INDEX "IDX_action_run_owner_id" ON action_run USING btree (owner_id)
CREATE INDEX "IDX_action_run_pull_request_id" ON action_run USING btree (pull_request_id)
CREATE INDEX "IDX_action_run_ref" ON action_run USING btree (ref)
CREATE INDEX "IDX_action_run_repo_id" ON action_run USING btree (repo_id)
CREATE INDEX "IDX_action_run_status" ON action_run USING btree (status)
CREATE INDEX "IDX_action_run_trigger_user_id" ON action_run USING btree (trigger_user_id)
CREATE INDEX "IDX_action_run_workflow_id" ON action_run USING btree (workflow_id)
CREATE INDEX "IDX_action_runner_last_active" ON action_runner USING btree (last_active)
CREATE INDEX "IDX_action_runner_last_online" ON action_runner USING btree (last_online)
CREATE INDEX "IDX_action_runner_owner_id" ON action_runner USING btree (owner_id)
CREATE INDEX "IDX_action_runner_repo_id" ON action_runner USING btree (repo_id)
CREATE INDEX "IDX_action_runner_token_owner_id" ON action_runner_token USING btree (owner_id)
CREATE INDEX "IDX_action_runner_token_repo_id" ON action_runner_token USING btree (repo_id)
CREATE INDEX "IDX_action_schedule_owner_id" ON action_schedule USING btree (owner_id)
CREATE INDEX "IDX_action_schedule_repo_id" ON action_schedule USING btree (repo_id)
CREATE INDEX "IDX_action_schedule_spec_next" ON action_schedule_spec USING btree (next)
CREATE INDEX "IDX_action_schedule_spec_repo_id" ON action_schedule_spec USING btree (repo_id)
CREATE INDEX "IDX_action_schedule_spec_schedule_id" ON action_schedule_spec USING btree (schedule_id)
CREATE INDEX "IDX_action_task_commit_sha" ON action_task USING btree (commit_sha)
CREATE INDEX "IDX_action_task_job_id" ON action_task USING btree (job_id)
CREATE INDEX "IDX_action_task_output_task_id" ON action_task_output USING btree (task_id)
CREATE INDEX "IDX_action_task_owner_id" ON action_task USING btree (owner_id)
CREATE INDEX "IDX_action_task_repo_id" ON action_task USING btree (repo_id)
CREATE INDEX "IDX_action_task_request_key" ON action_task USING btree (runner_id, runner_request_key)
CREATE INDEX "IDX_action_task_runner_id" ON action_task USING btree (runner_id)
CREATE INDEX "IDX_action_task_started" ON action_task USING btree (started)
CREATE INDEX "IDX_action_task_status" ON action_task USING btree (status)
CREATE INDEX "IDX_action_task_step_index" ON action_task_step USING btree (index)
CREATE INDEX "IDX_action_task_step_repo_id" ON action_task_step USING btree (repo_id)
CREATE INDEX "IDX_action_task_step_status" ON action_task_step USING btree (status)
CREATE INDEX "IDX_action_task_step_summary_repo_id" ON action_task_step_summary USING btree (repo_id)
CREATE INDEX "IDX_action_task_step_summary_task_id" ON action_task_step_summary USING btree (task_id)
CREATE INDEX "IDX_action_task_step_task_id" ON action_task_step USING btree (task_id)
CREATE INDEX "IDX_action_task_stopped_log_expired" ON action_task USING btree (stopped, log_expired)
CREATE INDEX "IDX_action_task_token_last_eight" ON action_task USING btree (token_last_eight)
CREATE INDEX "IDX_action_task_updated" ON action_task USING btree (updated)
CREATE INDEX "IDX_action_tasks_version_repo_id" ON action_tasks_version USING btree (repo_id)
CREATE INDEX "IDX_action_user_id_created_unix" ON action USING btree (user_id, created_unix)
CREATE INDEX "IDX_action_user_last_access" ON action_user USING btree (last_access)
CREATE INDEX "IDX_action_user_repo_id" ON action_user USING btree (repo_id)
CREATE INDEX "IDX_action_user_user_id" ON action_user USING btree (user_id)
CREATE INDEX "IDX_action_variable_repo_id" ON action_variable USING btree (repo_id)
CREATE INDEX "IDX_attachment_comment_id" ON attachment USING btree (comment_id)
CREATE INDEX "IDX_attachment_issue_id" ON attachment USING btree (issue_id)
CREATE INDEX "IDX_attachment_release_id" ON attachment USING btree (release_id)
CREATE INDEX "IDX_attachment_repo_id" ON attachment USING btree (repo_id)
CREATE INDEX "IDX_attachment_uploader_id" ON attachment USING btree (uploader_id)
CREATE INDEX "IDX_authorized_integ_resource_repo_integ_id_fkey" ON authorized_integ_resource_repo USING btree (integ_id)
CREATE INDEX "IDX_authorized_integ_resource_repo_repo_id_fkey" ON authorized_integ_resource_repo USING btree (repo_id)
CREATE INDEX "IDX_authorized_integration_user_id_fkey" ON authorized_integration USING btree (user_id)
CREATE INDEX "IDX_branch_deleted_unix" ON branch USING btree (deleted_unix)
CREATE INDEX "IDX_branch_is_deleted" ON branch USING btree (is_deleted)
CREATE INDEX "IDX_collaboration_created_unix" ON collaboration USING btree (created_unix)
CREATE INDEX "IDX_collaboration_repo_id" ON collaboration USING btree (repo_id)
CREATE INDEX "IDX_collaboration_updated_unix" ON collaboration USING btree (updated_unix)
CREATE INDEX "IDX_collaboration_user_id" ON collaboration USING btree (user_id)
CREATE INDEX "IDX_comment_created_unix" ON comment USING btree (created_unix)
CREATE INDEX "IDX_comment_dependent_issue_id" ON comment USING btree (dependent_issue_id)
CREATE INDEX "IDX_comment_issue_id" ON comment USING btree (issue_id)
CREATE INDEX "IDX_comment_poster_id" ON comment USING btree (poster_id)
CREATE INDEX "IDX_comment_ref_comment_id" ON comment USING btree (ref_comment_id)
CREATE INDEX "IDX_comment_ref_issue_id" ON comment USING btree (ref_issue_id)
CREATE INDEX "IDX_comment_ref_repo_id" ON comment USING btree (ref_repo_id)
CREATE INDEX "IDX_comment_review_id" ON comment USING btree (review_id)
CREATE INDEX "IDX_comment_type" ON comment USING btree (type)
CREATE INDEX "IDX_comment_updated_unix" ON comment USING btree (updated_unix)
CREATE INDEX "IDX_commit_status_context_hash" ON commit_status USING btree (context_hash)
CREATE INDEX "IDX_commit_status_created_unix" ON commit_status USING btree (created_unix)
CREATE INDEX "IDX_commit_status_index" ON commit_status USING btree (index)
CREATE INDEX "IDX_commit_status_index_max_index" ON commit_status_index USING btree (max_index)
CREATE INDEX "IDX_commit_status_repo_id" ON commit_status USING btree (repo_id)
CREATE INDEX "IDX_commit_status_sha" ON commit_status USING btree (sha)
CREATE INDEX "IDX_commit_status_summary_repo_id" ON commit_status_summary USING btree (repo_id)
CREATE INDEX "IDX_commit_status_summary_sha" ON commit_status_summary USING btree (sha)
CREATE INDEX "IDX_commit_status_updated_unix" ON commit_status USING btree (updated_unix)
CREATE INDEX "IDX_dbfs_data_meta_offset" ON dbfs_data USING btree (meta_id, blob_offset)
CREATE INDEX "IDX_deploy_key_key_id" ON deploy_key USING btree (key_id)
CREATE INDEX "IDX_deploy_key_repo_id" ON deploy_key USING btree (repo_id)
CREATE INDEX "IDX_email_address_uid" ON email_address USING btree (uid)
CREATE INDEX "IDX_external_login_user_provider" ON external_login_user USING btree (provider)
CREATE INDEX "IDX_external_login_user_user_id" ON external_login_user USING btree (user_id)
CREATE INDEX "IDX_federated_user_user_id" ON federated_user USING btree (user_id)
CREATE INDEX "IDX_federation_host_host_fqdn" ON federation_host USING btree (host_fqdn)
CREATE INDEX "IDX_federation_host_host_port" ON federation_host USING btree (host_port)
CREATE INDEX "IDX_follow_created_unix" ON follow USING btree (created_unix)
CREATE INDEX "IDX_forgejo_auth_token_login_source_id" ON forgejo_auth_token USING btree (login_source_id)
CREATE INDEX "IDX_forgejo_auth_token_uid" ON forgejo_auth_token USING btree (uid)
CREATE INDEX "IDX_forgejo_blocked_user_block_id" ON forgejo_blocked_user USING btree (block_id)
CREATE INDEX "IDX_forgejo_blocked_user_user_id" ON forgejo_blocked_user USING btree (user_id)
CREATE INDEX "IDX_forgejo_repo_flag_name" ON forgejo_repo_flag USING btree (name)
CREATE INDEX "IDX_forgejo_repo_flag_repo_id" ON forgejo_repo_flag USING btree (repo_id)
CREATE INDEX "IDX_gpg_key_key_id" ON gpg_key USING btree (key_id)
CREATE INDEX "IDX_gpg_key_owner_id" ON gpg_key USING btree (owner_id)
CREATE INDEX "IDX_hook_task_hook_id" ON hook_task USING btree (hook_id)
CREATE INDEX "IDX_issue_assignees_assignee_id" ON issue_assignees USING btree (assignee_id)
CREATE INDEX "IDX_issue_assignees_issue_id" ON issue_assignees USING btree (issue_id)
CREATE INDEX "IDX_issue_closed_unix" ON issue USING btree (closed_unix)
CREATE INDEX "IDX_issue_content_history_comment_id" ON issue_content_history USING btree (comment_id)
CREATE INDEX "IDX_issue_content_history_edited_unix" ON issue_content_history USING btree (edited_unix)
CREATE INDEX "IDX_issue_content_history_issue_id" ON issue_content_history USING btree (issue_id)
CREATE INDEX "IDX_issue_created_unix" ON issue USING btree (created_unix)
CREATE INDEX "IDX_issue_deadline_unix" ON issue USING btree (deadline_unix)
CREATE INDEX "IDX_issue_index_max_index" ON issue_index USING btree (max_index)
CREATE INDEX "IDX_issue_is_closed" ON issue USING btree (is_closed)
CREATE INDEX "IDX_issue_is_pull" ON issue USING btree (is_pull)
CREATE INDEX "IDX_issue_milestone_id" ON issue USING btree (milestone_id)
CREATE INDEX "IDX_issue_original_author_id" ON issue USING btree (original_author_id)
CREATE INDEX "IDX_issue_poster_id" ON issue USING btree (poster_id)
CREATE INDEX "IDX_issue_repo_id" ON issue USING btree (repo_id)
CREATE INDEX "IDX_issue_updated_unix" ON issue USING btree (updated_unix)
CREATE INDEX "IDX_issue_user_issue_id" ON issue_user USING btree (issue_id)
CREATE INDEX "IDX_issue_user_uid" ON issue_user USING btree (uid)
CREATE INDEX "IDX_label_created_unix" ON label USING btree (created_unix)
CREATE INDEX "IDX_label_org_id" ON label USING btree (org_id)
CREATE INDEX "IDX_label_repo_id" ON label USING btree (repo_id)
CREATE INDEX "IDX_label_updated_unix" ON label USING btree (updated_unix)
CREATE INDEX "IDX_language_stat_created_unix" ON language_stat USING btree (created_unix)
CREATE INDEX "IDX_language_stat_language" ON language_stat USING btree (language)
CREATE INDEX "IDX_language_stat_repo_id" ON language_stat USING btree (repo_id)
CREATE INDEX "IDX_lfs_lock_owner_id" ON lfs_lock USING btree (owner_id)
CREATE INDEX "IDX_lfs_lock_repo_id" ON lfs_lock USING btree (repo_id)
CREATE INDEX "IDX_lfs_meta_object_oid" ON lfs_meta_object USING btree (oid)
CREATE INDEX "IDX_lfs_meta_object_repository_id" ON lfs_meta_object USING btree (repository_id)
CREATE INDEX "IDX_lfs_meta_object_updated_unix" ON lfs_meta_object USING btree (updated_unix)
CREATE INDEX "IDX_login_source_created_unix" ON login_source USING btree (created_unix)
CREATE INDEX "IDX_login_source_is_active" ON login_source USING btree (is_active)
CREATE INDEX "IDX_login_source_is_sync_enabled" ON login_source USING btree (is_sync_enabled)
CREATE INDEX "IDX_login_source_updated_unix" ON login_source USING btree (updated_unix)
CREATE INDEX "IDX_milestone_created_unix" ON milestone USING btree (created_unix)
CREATE INDEX "IDX_milestone_repo_id" ON milestone USING btree (repo_id)
CREATE INDEX "IDX_milestone_updated_unix" ON milestone USING btree (updated_unix)
CREATE INDEX "IDX_mirror_next_update_unix" ON mirror USING btree (next_update_unix)
CREATE INDEX "IDX_mirror_repo_id" ON mirror USING btree (repo_id)
CREATE INDEX "IDX_mirror_updated_unix" ON mirror USING btree (updated_unix)
CREATE INDEX "IDX_notice_created_unix" ON notice USING btree (created_unix)
CREATE INDEX "IDX_notification_issue_id" ON notification USING btree (issue_id)
CREATE INDEX "IDX_notification_repo_id" ON notification USING btree (repo_id)
CREATE INDEX "IDX_notification_s" ON notification USING btree (user_id, status)
CREATE INDEX "IDX_notification_source" ON notification USING btree (source)
CREATE INDEX "IDX_notification_updated_unix" ON notification USING btree (updated_unix)
CREATE INDEX "IDX_oauth2_application_created_unix" ON oauth2_application USING btree (created_unix)
CREATE INDEX "IDX_oauth2_application_uid" ON oauth2_application USING btree (uid)
CREATE INDEX "IDX_oauth2_application_updated_unix" ON oauth2_application USING btree (updated_unix)
CREATE INDEX "IDX_oauth2_authorization_code_valid_until" ON oauth2_authorization_code USING btree (valid_until)
CREATE INDEX "IDX_oauth2_grant_application_id" ON oauth2_grant USING btree (application_id)
CREATE INDEX "IDX_oauth2_grant_user_id" ON oauth2_grant USING btree (user_id)
CREATE INDEX "IDX_org_user_is_public" ON org_user USING btree (is_public)
CREATE INDEX "IDX_org_user_org_id" ON org_user USING btree (org_id)
CREATE INDEX "IDX_org_user_uid" ON org_user USING btree (uid)
CREATE INDEX "IDX_package_blob_created_unix" ON package_blob USING btree (created_unix)
CREATE INDEX "IDX_package_blob_upload_updated_unix" ON package_blob_upload USING btree (updated_unix)
CREATE INDEX "IDX_package_cleanup_rule_enabled" ON package_cleanup_rule USING btree (enabled)
CREATE INDEX "IDX_package_cleanup_rule_owner_id" ON package_cleanup_rule USING btree (owner_id)
CREATE INDEX "IDX_package_cleanup_rule_type" ON package_cleanup_rule USING btree (type)
CREATE INDEX "IDX_package_file_blob_id" ON package_file USING btree (blob_id)
CREATE INDEX "IDX_package_file_composite_key" ON package_file USING btree (composite_key)
CREATE INDEX "IDX_package_file_created_unix" ON package_file USING btree (created_unix)
CREATE INDEX "IDX_package_file_lower_name" ON package_file USING btree (lower_name)
CREATE INDEX "IDX_package_file_version_id" ON package_file USING btree (version_id)
CREATE INDEX "IDX_package_lower_name" ON package USING btree (lower_name)
CREATE INDEX "IDX_package_owner_id" ON package USING btree (owner_id)
CREATE INDEX "IDX_package_property_name" ON package_property USING btree (name)
CREATE INDEX "IDX_package_property_ref_id" ON package_property USING btree (ref_id)
CREATE INDEX "IDX_package_property_ref_type" ON package_property USING btree (ref_type)
CREATE INDEX "IDX_package_repo_id" ON package USING btree (repo_id)
CREATE INDEX "IDX_package_type" ON package USING btree (type)
CREATE INDEX "IDX_package_version_created_unix" ON package_version USING btree (created_unix)
CREATE INDEX "IDX_package_version_is_internal" ON package_version USING btree (is_internal)
CREATE INDEX "IDX_package_version_lower_version" ON package_version USING btree (lower_version)
CREATE INDEX "IDX_package_version_package_id" ON package_version USING btree (package_id)
CREATE INDEX "IDX_project_board_created_unix" ON project_board USING btree (created_unix)
CREATE INDEX "IDX_project_board_project_id" ON project_board USING btree (project_id)
CREATE INDEX "IDX_project_board_updated_unix" ON project_board USING btree (updated_unix)
CREATE INDEX "IDX_project_created_unix" ON project USING btree (created_unix)
CREATE INDEX "IDX_project_is_closed" ON project USING btree (is_closed)
CREATE INDEX "IDX_project_issue_issue_id" ON project_issue USING btree (issue_id)
CREATE INDEX "IDX_project_issue_project_board_id" ON project_issue USING btree (project_board_id)
CREATE INDEX "IDX_project_issue_project_id" ON project_issue USING btree (project_id)
CREATE INDEX "IDX_project_owner_id" ON project USING btree (owner_id)
CREATE INDEX "IDX_project_repo_id" ON project USING btree (repo_id)
CREATE INDEX "IDX_project_title" ON project USING btree (title)
CREATE INDEX "IDX_project_updated_unix" ON project USING btree (updated_unix)
CREATE INDEX "IDX_public_key_fingerprint" ON public_key USING btree (fingerprint)
CREATE INDEX "IDX_public_key_owner_id" ON public_key USING btree (owner_id)
CREATE INDEX "IDX_pull_auto_merge_doer_id" ON pull_auto_merge USING btree (doer_id)
CREATE INDEX "IDX_pull_request_base_repo_id" ON pull_request USING btree (base_repo_id)
CREATE INDEX "IDX_pull_request_has_merged" ON pull_request USING btree (has_merged)
CREATE INDEX "IDX_pull_request_head_repo_id" ON pull_request USING btree (head_repo_id)
CREATE INDEX "IDX_pull_request_issue_id" ON pull_request USING btree (issue_id)
CREATE INDEX "IDX_pull_request_merged_unix" ON pull_request USING btree (merged_unix)
CREATE INDEX "IDX_pull_request_merger_id" ON pull_request USING btree (merger_id)
CREATE INDEX "IDX_push_mirror_last_update" ON push_mirror USING btree (last_update)
CREATE INDEX "IDX_push_mirror_repo_id" ON push_mirror USING btree (repo_id)
CREATE INDEX "IDX_quota_group_mapping_group_name" ON quota_group_mapping USING btree (group_name)
CREATE INDEX "IDX_quota_group_rule_mapping_group_name" ON quota_group_rule_mapping USING btree (group_name)
CREATE INDEX "IDX_reaction_comment_id" ON reaction USING btree (comment_id)
CREATE INDEX "IDX_reaction_created_unix" ON reaction USING btree (created_unix)
CREATE INDEX "IDX_reaction_issue_id" ON reaction USING btree (issue_id)
CREATE INDEX "IDX_reaction_original_author" ON reaction USING btree (original_author)
CREATE INDEX "IDX_reaction_original_author_id" ON reaction USING btree (original_author_id)
CREATE INDEX "IDX_reaction_type" ON reaction USING btree (type)
CREATE INDEX "IDX_reaction_user_id" ON reaction USING btree (user_id)
CREATE INDEX "IDX_release_created_unix" ON release USING btree (created_unix)
CREATE INDEX "IDX_release_original_author_id" ON release USING btree (original_author_id)
CREATE INDEX "IDX_release_publisher_id" ON release USING btree (publisher_id)
CREATE INDEX "IDX_release_repo_id" ON release USING btree (repo_id)
CREATE INDEX "IDX_release_sha1" ON release USING btree (sha1)
CREATE INDEX "IDX_release_tag_name" ON release USING btree (tag_name)
CREATE INDEX "IDX_renamed_branch_repo_id" ON renamed_branch USING btree (repo_id)
CREATE INDEX "IDX_repo_archive_download_count_release_id" ON repo_archive_download_count USING btree (release_id)
CREATE INDEX "IDX_repo_archive_download_count_repo_id" ON repo_archive_download_count USING btree (repo_id)
CREATE INDEX "IDX_repo_archiver_created_unix" ON repo_archiver USING btree (created_unix)
CREATE INDEX "IDX_repo_archiver_repo_id" ON repo_archiver USING btree (repo_id)
CREATE INDEX "IDX_repo_indexer_status_s" ON repo_indexer_status USING btree (repo_id, indexer_type)
CREATE INDEX "IDX_repo_redirect_lower_name" ON repo_redirect USING btree (lower_name)
CREATE INDEX "IDX_repo_transfer_created_unix" ON repo_transfer USING btree (created_unix)
CREATE INDEX "IDX_repo_transfer_updated_unix" ON repo_transfer USING btree (updated_unix)
CREATE INDEX "IDX_repo_unit_created_unix" ON repo_unit USING btree (created_unix)
CREATE INDEX "IDX_repo_unit_s" ON repo_unit USING btree (repo_id, type)
CREATE INDEX "IDX_repository_created_unix" ON repository USING btree (created_unix)
CREATE INDEX "IDX_repository_fork_id" ON repository USING btree (fork_id)
CREATE INDEX "IDX_repository_is_archived" ON repository USING btree (is_archived)
CREATE INDEX "IDX_repository_is_empty" ON repository USING btree (is_empty)
CREATE INDEX "IDX_repository_is_fork" ON repository USING btree (is_fork)
CREATE INDEX "IDX_repository_is_mirror" ON repository USING btree (is_mirror)
CREATE INDEX "IDX_repository_is_private" ON repository USING btree (is_private)
CREATE INDEX "IDX_repository_is_template" ON repository USING btree (is_template)
CREATE INDEX "IDX_repository_lower_name" ON repository USING btree (lower_name)
CREATE INDEX "IDX_repository_name" ON repository USING btree (name)
CREATE INDEX "IDX_repository_original_service_type" ON repository USING btree (original_service_type)
CREATE INDEX "IDX_repository_owner_id" ON repository USING btree (owner_id)
CREATE INDEX "IDX_repository_template_id" ON repository USING btree (template_id)
CREATE INDEX "IDX_repository_updated_unix" ON repository USING btree (updated_unix)
CREATE INDEX "IDX_review_created_unix" ON review USING btree (created_unix)
CREATE INDEX "IDX_review_issue_id" ON review USING btree (issue_id)
CREATE INDEX "IDX_review_reviewer_id" ON review USING btree (reviewer_id)
CREATE INDEX "IDX_review_state_pull_id" ON review_state USING btree (pull_id)
CREATE INDEX "IDX_review_updated_unix" ON review USING btree (updated_unix)
CREATE INDEX "IDX_secret_owner_id" ON secret USING btree (owner_id)
CREATE INDEX "IDX_secret_repo_id" ON secret USING btree (repo_id)
CREATE INDEX "IDX_star_created_unix" ON star USING btree (created_unix)
CREATE INDEX "IDX_stopwatch_issue_id" ON stopwatch USING btree (issue_id)
CREATE INDEX "IDX_stopwatch_user_id" ON stopwatch USING btree (user_id)
CREATE INDEX "IDX_task_doer_id" ON task USING btree (doer_id)
CREATE INDEX "IDX_task_owner_id" ON task USING btree (owner_id)
CREATE INDEX "IDX_task_repo_id" ON task USING btree (repo_id)
CREATE INDEX "IDX_task_status" ON task USING btree (status)
CREATE INDEX "IDX_team_invite_created_unix" ON team_invite USING btree (created_unix)
CREATE INDEX "IDX_team_invite_invited_id" ON team_invite USING btree (invited_id)
CREATE INDEX "IDX_team_invite_org_id" ON team_invite USING btree (org_id)
CREATE INDEX "IDX_team_invite_team_id" ON team_invite USING btree (team_id)
CREATE INDEX "IDX_team_invite_token" ON team_invite USING btree (token)
CREATE INDEX "IDX_team_invite_updated_unix" ON team_invite USING btree (updated_unix)
CREATE INDEX "IDX_team_org_id" ON team USING btree (org_id)
CREATE INDEX "IDX_team_repo_org_id" ON team_repo USING btree (org_id)
CREATE INDEX "IDX_team_unit_org_id" ON team_unit USING btree (org_id)
CREATE INDEX "IDX_team_user_org_id" ON team_user USING btree (org_id)
CREATE INDEX "IDX_topic_created_unix" ON topic USING btree (created_unix)
CREATE INDEX "IDX_topic_updated_unix" ON topic USING btree (updated_unix)
CREATE INDEX "IDX_tracked_time_issue_id" ON tracked_time USING btree (issue_id)
CREATE INDEX "IDX_tracked_time_user_id" ON tracked_time USING btree (user_id)
CREATE INDEX "IDX_two_factor_created_unix" ON two_factor USING btree (created_unix)
CREATE INDEX "IDX_two_factor_updated_unix" ON two_factor USING btree (updated_unix)
CREATE INDEX "IDX_user_badge_user_id" ON user_badge USING btree (user_id)
CREATE INDEX "IDX_user_created_unix" ON "user" USING btree (created_unix)
CREATE INDEX "IDX_user_is_active" ON "user" USING btree (is_active)
CREATE INDEX "IDX_user_last_login_unix" ON "user" USING btree (last_login_unix)
CREATE INDEX "IDX_user_open_id_uid" ON user_open_id USING btree (uid)
CREATE INDEX "IDX_user_redirect_lower_name" ON user_redirect USING btree (lower_name)
CREATE INDEX "IDX_user_setting_setting_key" ON user_setting USING btree (setting_key)
CREATE INDEX "IDX_user_setting_user_id" ON user_setting USING btree (user_id)
CREATE INDEX "IDX_user_updated_unix" ON "user" USING btree (updated_unix)
CREATE INDEX "IDX_watch_created_unix" ON watch USING btree (created_unix)
CREATE INDEX "IDX_watch_updated_unix" ON watch USING btree (updated_unix)
CREATE INDEX "IDX_webauthn_credential_created_unix" ON webauthn_credential USING btree (created_unix)
CREATE INDEX "IDX_webauthn_credential_credential_id" ON webauthn_credential USING btree (credential_id)
CREATE INDEX "IDX_webauthn_credential_updated_unix" ON webauthn_credential USING btree (updated_unix)
CREATE INDEX "IDX_webauthn_credential_user_id" ON webauthn_credential USING btree (user_id)
CREATE INDEX "IDX_webhook_created_unix" ON webhook USING btree (created_unix)
CREATE INDEX "IDX_webhook_is_active" ON webhook USING btree (is_active)
CREATE INDEX "IDX_webhook_owner_id" ON webhook USING btree (owner_id)
CREATE INDEX "IDX_webhook_repo_id" ON webhook USING btree (repo_id)
CREATE INDEX "IDX_webhook_updated_unix" ON webhook USING btree (updated_unix)
CREATE UNIQUE INDEX "UQE_access_s" ON access USING btree (user_id, repo_id)
CREATE UNIQUE INDEX "UQE_access_token_token_hash" ON access_token USING btree (token_hash)
CREATE UNIQUE INDEX "UQE_action_artifact_runid_name_path" ON action_artifact USING btree (run_id, artifact_path, artifact_name)
CREATE UNIQUE INDEX "UQE_action_run_job_handle" ON action_run_job USING btree (handle)
CREATE UNIQUE INDEX "UQE_action_run_repo_index" ON action_run USING btree (repo_id, index)
CREATE UNIQUE INDEX "UQE_action_runner_token_hash" ON action_runner USING btree (token_hash)
CREATE UNIQUE INDEX "UQE_action_runner_token_token" ON action_runner_token USING btree (token)
CREATE UNIQUE INDEX "UQE_action_runner_uuid" ON action_runner USING btree (uuid)
CREATE UNIQUE INDEX "UQE_action_task_output_task_id_output_key" ON action_task_output USING btree (task_id, output_key)
CREATE UNIQUE INDEX "UQE_action_task_step_summary_step_id" ON action_task_step_summary USING btree (step_id)
CREATE UNIQUE INDEX "UQE_action_task_step_task_index" ON action_task_step USING btree (task_id, index)
CREATE UNIQUE INDEX "UQE_action_task_token_hash" ON action_task USING btree (token_hash)
CREATE UNIQUE INDEX "UQE_action_tasks_version_owner_repo" ON action_tasks_version USING btree (owner_id, repo_id)
CREATE UNIQUE INDEX "UQE_action_user_action_user_index" ON action_user USING btree (user_id, repo_id)
CREATE UNIQUE INDEX "UQE_action_variable_owner_repo_name" ON action_variable USING btree (owner_id, repo_id, name)
CREATE UNIQUE INDEX "UQE_attachment_uuid" ON attachment USING btree (uuid)
CREATE UNIQUE INDEX "UQE_authorized_integration_s" ON authorized_integration USING btree (issuer, audience)
CREATE UNIQUE INDEX "UQE_branch_s" ON branch USING btree (repo_id, name)
CREATE UNIQUE INDEX "UQE_collaboration_s" ON collaboration USING btree (repo_id, user_id)
CREATE UNIQUE INDEX "UQE_commit_status_index_repo_sha" ON commit_status_index USING btree (repo_id, sha)
CREATE UNIQUE INDEX "UQE_commit_status_repo_sha_index" ON commit_status USING btree (index, repo_id, sha)
CREATE UNIQUE INDEX "UQE_commit_status_summary_repo_id_sha" ON commit_status_summary USING btree (repo_id, sha)
CREATE UNIQUE INDEX "UQE_dbfs_meta_full_path" ON dbfs_meta USING btree (full_path)
CREATE UNIQUE INDEX "UQE_deploy_key_s" ON deploy_key USING btree (key_id, repo_id)
CREATE UNIQUE INDEX "UQE_email_address_email" ON email_address USING btree (email)
CREATE UNIQUE INDEX "UQE_email_address_lower_email" ON email_address USING btree (lower_email)
CREATE UNIQUE INDEX "UQE_email_hash_email" ON email_hash USING btree (email)
CREATE UNIQUE INDEX "UQE_federated_user_federation_user_mapping" ON federated_user USING btree (external_id, federation_host_id)
CREATE UNIQUE INDEX "UQE_federated_user_follower_fuf_rel" ON federated_user_follower USING btree (followed_user_id, following_user_id)
CREATE UNIQUE INDEX "UQE_federated_user_key_id" ON federated_user USING btree (key_id)
CREATE UNIQUE INDEX "UQE_federation_host_federation_host" ON federation_host USING btree (host_fqdn, host_port)
CREATE UNIQUE INDEX "UQE_federation_host_key_id" ON federation_host USING btree (key_id)
CREATE UNIQUE INDEX "UQE_follow_follow" ON follow USING btree (user_id, follow_id)
CREATE UNIQUE INDEX "UQE_following_repo_federation_repo_mapping" ON following_repo USING btree (repo_id, external_id, federation_host_id)
CREATE UNIQUE INDEX "UQE_forgejo_auth_token_lookup_key" ON forgejo_auth_token USING btree (lookup_key)
CREATE UNIQUE INDEX "UQE_forgejo_repo_flag_s" ON forgejo_repo_flag USING btree (repo_id, name)
CREATE UNIQUE INDEX "UQE_hook_task_uuid" ON hook_task USING btree (uuid)
CREATE UNIQUE INDEX "UQE_issue_dependency_issue_dependency" ON issue_dependency USING btree (issue_id, dependency_id)
CREATE UNIQUE INDEX "UQE_issue_label_s" ON issue_label USING btree (issue_id, label_id)
CREATE UNIQUE INDEX "UQE_issue_repo_index" ON issue USING btree (repo_id, index)
CREATE UNIQUE INDEX "UQE_issue_user_uid_to_issue" ON issue_user USING btree (uid, issue_id)
CREATE UNIQUE INDEX "UQE_issue_watch_watch" ON issue_watch USING btree (user_id, issue_id)
CREATE UNIQUE INDEX "UQE_language_stat_s" ON language_stat USING btree (repo_id, language)
CREATE UNIQUE INDEX "UQE_lfs_meta_object_s" ON lfs_meta_object USING btree (oid, repository_id)
CREATE UNIQUE INDEX "UQE_login_source_name" ON login_source USING btree (name)
CREATE UNIQUE INDEX "UQE_oauth2_application_client_id" ON oauth2_application USING btree (client_id)
CREATE UNIQUE INDEX "UQE_oauth2_authorization_code_code" ON oauth2_authorization_code USING btree (code)
CREATE UNIQUE INDEX "UQE_oauth2_grant_user_application" ON oauth2_grant USING btree (user_id, application_id)
CREATE UNIQUE INDEX "UQE_org_user_s" ON org_user USING btree (uid, org_id)
CREATE UNIQUE INDEX "UQE_package_blob_blake2b" ON package_blob USING btree (hash_blake2b)
CREATE UNIQUE INDEX "UQE_package_blob_md5" ON package_blob USING btree (hash_md5)
CREATE UNIQUE INDEX "UQE_package_blob_sha1" ON package_blob USING btree (hash_sha1)
CREATE UNIQUE INDEX "UQE_package_blob_sha256" ON package_blob USING btree (hash_sha256)
CREATE UNIQUE INDEX "UQE_package_blob_sha512" ON package_blob USING btree (hash_sha512)
CREATE UNIQUE INDEX "UQE_package_cleanup_rule_s" ON package_cleanup_rule USING btree (owner_id, type)
CREATE UNIQUE INDEX "UQE_package_file_s" ON package_file USING btree (version_id, lower_name, composite_key)
CREATE UNIQUE INDEX "UQE_package_s" ON package USING btree (owner_id, type, lower_name)
CREATE UNIQUE INDEX "UQE_package_version_s" ON package_version USING btree (package_id, lower_version)
CREATE UNIQUE INDEX "UQE_project_board_project_sorting" ON project_board USING btree (sorting, project_id)
CREATE UNIQUE INDEX "UQE_project_issue_column_sorting" ON project_issue USING btree (project_board_id, sorting)
CREATE UNIQUE INDEX "UQE_project_issue_project_issue" ON project_issue USING btree (issue_id, project_id)
CREATE UNIQUE INDEX "UQE_protected_branch_s" ON protected_branch USING btree (repo_id, branch_name)
CREATE UNIQUE INDEX "UQE_pull_auto_merge_pull_id" ON pull_auto_merge USING btree (pull_id)
CREATE UNIQUE INDEX "UQE_quota_group_mapping_qgm_kmg" ON quota_group_mapping USING btree (kind, mapped_id, group_name)
CREATE UNIQUE INDEX "UQE_quota_group_rule_mapping_qgrm_gr" ON quota_group_rule_mapping USING btree (group_name, rule_name)
CREATE UNIQUE INDEX "UQE_reaction_s" ON reaction USING btree (type, issue_id, comment_id, user_id, original_author_id, original_author)
CREATE UNIQUE INDEX "UQE_release_n" ON release USING btree (repo_id, tag_name)
CREATE UNIQUE INDEX "UQE_repo_archive_download_count_s" ON repo_archive_download_count USING btree (repo_id, release_id, type)
CREATE UNIQUE INDEX "UQE_repo_archiver_s" ON repo_archiver USING btree (repo_id, type, commit_id)
CREATE UNIQUE INDEX "UQE_repo_redirect_s" ON repo_redirect USING btree (owner_id, lower_name)
CREATE UNIQUE INDEX "UQE_repository_s" ON repository USING btree (owner_id, lower_name)
CREATE UNIQUE INDEX "UQE_review_state_pull_commit_user" ON review_state USING btree (user_id, pull_id, commit_sha)
CREATE UNIQUE INDEX "UQE_secret_owner_repo_name" ON secret USING btree (owner_id, repo_id, name)
CREATE UNIQUE INDEX "UQE_star_s" ON star USING btree (uid, repo_id)
CREATE UNIQUE INDEX "UQE_system_setting_setting_key" ON system_setting USING btree (setting_key)
CREATE UNIQUE INDEX "UQE_team_invite_team_mail" ON team_invite USING btree (team_id, email)
CREATE UNIQUE INDEX "UQE_team_repo_s" ON team_repo USING btree (team_id, repo_id)
CREATE UNIQUE INDEX "UQE_team_unit_s" ON team_unit USING btree (team_id, type)
CREATE UNIQUE INDEX "UQE_team_user_s" ON team_user USING btree (team_id, uid)
CREATE UNIQUE INDEX "UQE_topic_name" ON topic USING btree (name)
CREATE UNIQUE INDEX "UQE_two_factor_uid" ON two_factor USING btree (uid)
CREATE UNIQUE INDEX "UQE_upload_uuid" ON upload USING btree (uuid)
CREATE UNIQUE INDEX "UQE_user_lower_name" ON "user" USING btree (lower_name)
CREATE UNIQUE INDEX "UQE_user_name" ON "user" USING btree (name)
CREATE UNIQUE INDEX "UQE_user_open_id_uri" ON user_open_id USING btree (uri)
CREATE UNIQUE INDEX "UQE_user_redirect_s" ON user_redirect USING btree (lower_name)
CREATE UNIQUE INDEX "UQE_user_setting_key_userid" ON user_setting USING btree (user_id, setting_key)
CREATE UNIQUE INDEX "UQE_watch_watch" ON watch USING btree (user_id, repo_id)
CREATE UNIQUE INDEX "UQE_webauthn_credential_s" ON webauthn_credential USING btree (lower_name, user_id)
ALTER TABLE ONLY access ADD CONSTRAINT access_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY access_token_resource_repo ADD CONSTRAINT access_token_resource_repo_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY access_token_resource_repo ADD CONSTRAINT access_token_resource_repo_token_id_fkey FOREIGN KEY (token_id) REFERENCES access_token(id)
ALTER TABLE ONLY access ADD CONSTRAINT access_user_id_fkey FOREIGN KEY (user_id) REFERENCES "user"(id)
ALTER TABLE ONLY action_runner_token ADD CONSTRAINT action_runner_token_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES "user"(id)
ALTER TABLE ONLY action_runner_token ADD CONSTRAINT action_runner_token_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY action_task_step_summary ADD CONSTRAINT action_task_step_summary_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY action_task_step_summary ADD CONSTRAINT action_task_step_summary_step_id_fkey FOREIGN KEY (step_id) REFERENCES action_task_step(id)
ALTER TABLE ONLY action_task_step_summary ADD CONSTRAINT action_task_step_summary_task_id_fkey FOREIGN KEY (task_id) REFERENCES action_task(id)
ALTER TABLE ONLY action_user ADD CONSTRAINT action_user_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY action_user ADD CONSTRAINT action_user_user_id_fkey FOREIGN KEY (user_id) REFERENCES "user"(id)
ALTER TABLE ONLY authorized_integ_resource_repo ADD CONSTRAINT authorized_integ_resource_repo_integ_id_fkey FOREIGN KEY (integ_id) REFERENCES authorized_integration(id)
ALTER TABLE ONLY authorized_integ_resource_repo ADD CONSTRAINT authorized_integ_resource_repo_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY authorized_integration ADD CONSTRAINT authorized_integration_user_id_fkey FOREIGN KEY (user_id) REFERENCES "user"(id)
ALTER TABLE ONLY collaboration ADD CONSTRAINT collaboration_repo_id_fkey FOREIGN KEY (repo_id) REFERENCES repository(id)
ALTER TABLE ONLY collaboration ADD CONSTRAINT collaboration_user_id_fkey FOREIGN KEY (user_id) REFERENCES "user"(id)
ALTER TABLE ONLY forgejo_auth_token ADD CONSTRAINT forgejo_auth_token_login_source_id_fkey FOREIGN KEY (login_source_id) REFERENCES login_source(id)
ALTER TABLE ONLY forgejo_auth_token ADD CONSTRAINT forgejo_auth_token_uid_fkey FOREIGN KEY (uid) REFERENCES "user"(id)
ALTER TABLE ONLY pull_request ADD CONSTRAINT pull_request_base_repo_id_fkey FOREIGN KEY (base_repo_id) REFERENCES repository(id)
ALTER TABLE ONLY pull_request ADD CONSTRAINT pull_request_issue_id_fkey FOREIGN KEY (issue_id) REFERENCES issue(id)
ALTER TABLE ONLY stopwatch ADD CONSTRAINT stopwatch_issue_id_fkey FOREIGN KEY (issue_id) REFERENCES issue(id)
ALTER TABLE ONLY stopwatch ADD CONSTRAINT stopwatch_user_id_fkey FOREIGN KEY (user_id) REFERENCES "user"(id)
ALTER TABLE ONLY team_invite ADD CONSTRAINT team_invite_invited_id_fkey FOREIGN KEY (invited_id) REFERENCES "user"(id)
ALTER TABLE ONLY tracked_time ADD CONSTRAINT tracked_time_issue_id_fkey FOREIGN KEY (issue_id) REFERENCES issue(id)
ALTER TABLE ONLY tracked_time ADD CONSTRAINT tracked_time_user_id_fkey FOREIGN KEY (user_id) REFERENCES "user"(id)
