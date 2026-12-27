# real-time-india-aqi-data-warehouse
An end-to-end Medallion Architecture (Bronze -> Silver -> Gold) data engineering and analytics pipeline that ingests live air quality telemetry across Indian monitoring stations from the OpenAQ v3 REST API, transforms and deduplicates sensor streams using PySpark, loads a SQL Server Express Star Schema via JDBC  and visualizes health risk against 
