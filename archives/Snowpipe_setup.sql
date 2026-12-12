-- 1. Where do we create snowflake account : Mumbai-------------------------------
-- 2. create s3 bucket in same region      : Mumbai--------------------------------
-- 3. Upload data in to s3 bucket (netflix_titles.csv)--------------------------------------
-- 4. Create an IAM ROLE (for snowflake reading data from s3 bucket)-------------------------
--     a: Create a policy 

-- {
-- 	"Version": "2012-10-17",
-- 	"Statement": [
-- 		{
-- 			"Effect": "Allow",
-- 			"Action": [
-- 				"s3:GetObject",
-- 				"s3:GetObjectVersion"
-- 			],
-- 			"Resource": "arn:aws:s3:::netflix-analytics-s3"
-- 		},
-- 		{
-- 			"Effect": "Allow",
-- 			"Action": [
-- 				"s3:ListBucket",
-- 				"s3:GetBucketLocation"
-- 			],
-- 			"Resource": "arn:aws:s3:::netflix-analytics-s3",
-- 			"Condition": {
-- 				"StringLike": {
-- 					"s3:prefix": [
-- 						""
-- 					]
-- 				}
-- 			}
-- 		}
-- 	]
-- }



--- 5. CREATE A DATABASE AND SCHEMA--------------------------

CREATE DATABASE Netflix_Analytics_DB;
CREATE SCHEMA RAW;


---- 6. SNOWPIPE CREATION----------------------------------------


CREATE STORAGE INTEGRATION NETFLIX_S3_INTEGRATION
TYPE = EXTERNAL_STAGE
STORAGE_PROVIDER = 'S3'
ENABLED = TRUE
STORAGE_AWS_ROLE_ARN =
'arn:aws:iam::974669691577:role/Netflix_Analytics_Role'
STORAGE_ALLOWED_LOCATIONS =
('s3://netflix-analytics-s3');

DESC INTEGRATION NETFLIX_S3_INTEGRATION;


-- 7. Update Trust policy in iam role of AWS ------------------------

-- {
-- 	"Version": "2012-10-17",
-- 	"Statement": [
-- 		{
-- 			"Effect": "Allow",
-- 			"Principal": {
-- 				"AWS": "arn:aws:iam::872832034101:user/fy5i2000-s"
-- 			},
-- 			"Action": "sts:AssumeRole",
-- 			"Condition": {
-- 				"StringEquals": {
-- 					"sts:ExternalId": "LB50341_SFCRole=5_mKMiScZE2eVhMjIKRFJzw+KC71U="
-- 				}
-- 			}
-- 		}
-- 	]
-- }


-- 8. Verify your snowpipe integration ----------------------------------------

SELECT SYSTEM$VALIDATE_STORAGE_INTEGRATION(
    'NETFLIX_S3_INTEGRATION',
    's3://netflix-analytics-s3/',
    'netflix_titles.csv',
    'READ'
);

-- 9. CREATE A STAGE FROM SNOWPIPE-------------

USE ROLE ACCOUNTADMIN;
USE DATABASE Netflix_Analytics_DB;
USE SCHEMA RAW;

CREATE OR REPLACE STAGE NETFLIX_ANALYTICS_STAGE
URL = 's3://netflix-analytics-s3/'
STORAGE_INTEGRATION = NETFLIX_S3_INTEGRATION;


LIST @NETFLIX_ANALYTICS_STAGE;


SHOW STAGES IN SCHEMA Netflix_Analytics_DB.RAW;
SHOW STAGES IN ACCOUNT;



-- 10. Create a target table -----------------------------

CREATE TABLE NETFLIX_ANALYTICS_TABLE(
    show_id VARCHAR,
    type VARCHAR,
    title VARCHAR,
    director VARCHAR,
    "CAST" VARCHAR,
    country VARCHAR,
    date_added DATE,
    release_year NUMBER,
    rating VARCHAR,
    duration VARCHAR,
    listed_in VARCHAR,
    description VARCHAR
);



-- 11. Create a file format -----------------------------

CREATE OR REPLACE FILE FORMAT NETFLIX_ANALYTICS_CSV_FORMAT
  TYPE = CSV
  FIELD_DELIMITER = ','
  PARSE_HEADER = TRUE
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  TRIM_SPACE = TRUE
  DATE_FORMAT = 'MMMM DD, YYYY'
  NULL_IF = ('NULL', 'null', '');



-- 12. Creating snowpipe -------------------------------

CREATE OR REPLACE PIPE NETFLIX_ANALYTICS_PIPE
  AUTO_INGEST = TRUE
AS
COPY INTO NETFLIX_ANALYTICS_TABLE
FROM @NETFLIX_ANALYTICS_STAGE
FILE_FORMAT = (FORMAT_NAME = 'NETFLIX_ANALYTICS_CSV_FORMAT')
MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
ON_ERROR = 'CONTINUE';


DESC PIPE NETFLIX_ANALYTICS_PIPE;

alter pipe NETFLIX_ANALYTICS_PIPE refresh;

select * from NETFLIX_ANALYTICS_TABLE;

