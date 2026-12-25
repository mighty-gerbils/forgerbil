INSERT INTO project (title, owner_id, repo_id, creator_id, is_closed, board_type, card_type, type, created_unix, updated_unix) VALUES ('Plan', 0, 1, 1, FALSE, 0, 0, 2, 1700000000, 1700000000);
INSERT INTO project_board (title, "default", sorting, project_id, creator_id, created_unix, updated_unix) VALUES ('a', TRUE, 0, 1, 1, 1700000000, 1700000000), ('b', FALSE, 0, 1, 1, 1700000000, 1700000000), ('c', FALSE, 0, 1, 1, 1700000000, 1700000000);
INSERT INTO project_issue (issue_id, project_id, project_board_id, sorting) VALUES (1, 1, 1, 0), (2, 1, 1, 0), (3, 1, 1, 5), (4, 1, 2, 0), (4, 1, 2, 1);
UPDATE action_runner_token SET deleted = 1700000000 WHERE id = 2;
INSERT INTO action_runner_token (token, owner_id, repo_id, is_active, created, updated) VALUES ('nobodystoken', 999, 0, TRUE, 1700000000, 1700000000);
