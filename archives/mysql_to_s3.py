import pymysql
import pandas as pd
import boto3
from io import StringIO
import os

# 1. Connect to MySQL
connection = pymysql.connect(
    host="localhost",
    user="root",
    password="root",
    database="Netflix_Analytics"
)


# 2. Fetch data from MySQL ##################################################

query = "SELECT * FROM Netflix_Analytics"

df = pd.read_sql(query, connection)

connection.close()

print("Data fetched successfully!")
print(df.head())


# 3. Convert data into CSV #####################################################
csv_buffer = StringIO()
df.to_csv(csv_buffer, index=False)




# 4. Connect to AWS S3 #########################################################
s3 = boto3.client(
    "s3",
    aws_access_key_id=os.environ["AWS_ACCESS_KEY_ID"],
    aws_secret_access_key=os.environ["AWS_SECRET_ACCESS_KEY"],
    region_name="ap-south-1"
)

# 5. Upload CSV to S3 #########################################################
s3.put_object(
    Bucket="netflix-analytics-s3",
    Key="netflix_titles.csv",
    Body=csv_buffer.getvalue()
)

print("Data uploaded successfully to S3!")