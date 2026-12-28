CREATE TABLE forgerbil_vulnerability ( id bigint NOT NULL, repo_id bigint NOT NULL, number bigint NOT NULL, reporter_id bigint NOT NULL, state bigint NOT NULL, title text NOT NULL, severity bigint NOT NULL, affected text NOT NULL, content text NOT NULL, created_unix bigint NOT NULL, updated_unix bigint NOT NULL, public_title text NOT NULL, public_severity bigint NOT NULL, public_affected text NOT NULL, public_fixed text NOT NULL, public_cve text NOT NULL, public_content text NOT NULL, public_names bigint NOT NULL, published_unix bigint NOT NULL, corrected_unix bigint NOT NULL )
CREATE SEQUENCE forgerbil_vulnerability_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgerbil_vulnerability_id_seq OWNED BY forgerbil_vulnerability.id
ALTER TABLE ONLY forgerbil_vulnerability ALTER COLUMN id SET DEFAULT nextval('forgerbil_vulnerability_id_seq'::regclass)
CREATE TABLE forgerbil_vulnerability_comment ( id bigint NOT NULL, repo_id bigint NOT NULL, vulnerability_id bigint NOT NULL, poster_id bigint NOT NULL, content text NOT NULL, created_unix bigint NOT NULL, updated_unix bigint NOT NULL )
CREATE SEQUENCE forgerbil_vulnerability_comment_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgerbil_vulnerability_comment_id_seq OWNED BY forgerbil_vulnerability_comment.id
ALTER TABLE ONLY forgerbil_vulnerability_comment ALTER COLUMN id SET DEFAULT nextval('forgerbil_vulnerability_comment_id_seq'::regclass)
CREATE TABLE forgerbil_vulnerability_repo ( id bigint NOT NULL, repo_id bigint NOT NULL, created_unix bigint NOT NULL )
CREATE SEQUENCE forgerbil_vulnerability_repo_id_seq START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1
ALTER SEQUENCE forgerbil_vulnerability_repo_id_seq OWNED BY forgerbil_vulnerability_repo.id
ALTER TABLE ONLY forgerbil_vulnerability_repo ALTER COLUMN id SET DEFAULT nextval('forgerbil_vulnerability_repo_id_seq'::regclass)
ALTER TABLE ONLY forgerbil_vulnerability ADD CONSTRAINT forgerbil_vulnerability_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgerbil_vulnerability_comment ADD CONSTRAINT forgerbil_vulnerability_comment_pkey PRIMARY KEY (id)
ALTER TABLE ONLY forgerbil_vulnerability_repo ADD CONSTRAINT forgerbil_vulnerability_repo_pkey PRIMARY KEY (id)
CREATE UNIQUE INDEX "UQE_forgerbil_vulnerability_number" ON forgerbil_vulnerability USING btree (repo_id, number)
CREATE INDEX "IDX_forgerbil_vulnerability_reporter_id" ON forgerbil_vulnerability USING btree (reporter_id)
CREATE INDEX "IDX_forgerbil_vulnerability_comment_vulnerability_id" ON forgerbil_vulnerability_comment USING btree (vulnerability_id)
CREATE INDEX "IDX_forgerbil_vulnerability_comment_poster_id" ON forgerbil_vulnerability_comment USING btree (poster_id)
CREATE UNIQUE INDEX "UQE_forgerbil_vulnerability_repo_repo_id" ON forgerbil_vulnerability_repo USING btree (repo_id)
