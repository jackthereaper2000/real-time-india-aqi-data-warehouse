Use Master;

CREATE DATABASE AirQualityDW;

ALTER DATABASE AirQualityDW SET RECOVERY SIMPLE; -- Keeps log file small

USE AirQualityDW;

-- 1. Staging Table (Truncated after each batch)
CREATE TABLE stg_air_quality (
 location_id INT,
 location_name NVARCHAR(150),
 city NVARCHAR(100),
 latitude FLOAT,
 longitude FLOAT,
 parameter_code VARCHAR(20),
 unit VARCHAR(20),
 reading_value FLOAT,
 measured_at_ist DATETIME2
);
-- 2. Dimension: Location
CREATE TABLE dim_location (
 location_key INT IDENTITY(1,1) PRIMARY KEY,
 location_id INT UNIQUE NOT NULL,
 location_name NVARCHAR(150),
 city NVARCHAR(100),
 latitude FLOAT,
 longitude FLOAT
);
-- 3. Dimension: Pollutant (Pre-populated with WHO 24-hr safe guidelines)
CREATE TABLE dim_pollutant (
 pollutant_key INT IDENTITY(1,1) PRIMARY KEY,
 parameter_code VARCHAR(20) UNIQUE NOT NULL,
 pollutant_name VARCHAR(50),
 unit VARCHAR(20),
 who_safe_limit FLOAT
);
INSERT INTO dim_pollutant (parameter_code, pollutant_name, unit, who_safe_limit) VALUES
('pm25', 'Fine Particulate Matter (PM2.5)', 'µg/m³', 15.0),
('pm10', 'Coarse Particulate Matter (PM10)', 'µg/m³', 45.0),
('no2', 'Nitrogen Dioxide (NO2)', 'µg/m³', 25.0),
('co', 'Carbon Monoxide (CO)', 'mg/m³', 4.0);
-- 4. Fact Table: Hourly Air Quality Metrics
CREATE TABLE fact_air_quality (
 fact_id BIGINT IDENTITY(1,1) PRIMARY KEY,
 location_key INT NOT NULL FOREIGN KEY REFERENCES dim_location(location_key),
 pollutant_key INT NOT NULL FOREIGN KEY REFERENCES dim_pollutant(pollutant_key),
 reading_hour DATETIME2 NOT NULL,
 avg_reading FLOAT CHECK (avg_reading >= 0),
 max_reading FLOAT CHECK (max_reading >= 0),
 sample_count INT,
 CONSTRAINT UQ_Fact_Grain UNIQUE (location_key, pollutant_key, reading_hour)
);
-- 5. ETL Audit Log (Shows data vernance to interviewers)
CREATE TABLE etl_audit_log (
 audit_id INT IDENTITY(1,1) PRIMARY KEY,
 batch_timestamp DATETIME2 DEFAULT SYSDATETIME(),
 rows_staged INT,
 rows_upserted INT
);

USE AirQualityDW;

CREATE OR ALTER PROCEDURE sp_upsert_air_quality_dw
AS
BEGIN
    SET NOCOUNT ON;
END
 DECLARE @staged INT = (SELECT COUNT(*) FROM stg_air_quality);
 -- 1. Upsert New Stations into dim_location
 MERGE dim_location AS target
 USING (
 SELECT DISTINCT location_id, location_name, city, latitude, longitude
 FROM stg_air_quality
 ) AS source
 ON target.location_id = source.location_id
 WHEN NOT MATCHED THEN
 INSERT (location_id, location_name, city, latitude, longitude)
 VALUES (source.location_id, source.location_name, source.city, source.latitude, source.longitude);
 -- 2. Aggregate & Upsert Hourly Fact Records
 ;WITH HourlyRollup AS (
 SELECT
 l.location_key,
 p.pollutant_key,
 DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0) AS reading_hour,
 ROUND(AVG(s.reading_value), 2) AS avg_reading,
 ROUND(MAX(s.reading_value), 2) AS max_reading,
 COUNT(*) AS sample_count
 FROM stg_air_quality s
 JOIN dim_location l ON s.location_id = l.location_id
 JOIN dim_pollutant p ON s.parameter_code = p.parameter_code
 GROUP BY
 l.location_key,
 p.pollutant_key,
 DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0)
 )
 MERGE fact_air_quality AS target
 USING HourlyRollup AS source
 ON target.location_key = source.location_key
 AND target.pollutant_key = source.pollutant_key
 AND target.reading_hour = source.reading_hour
 WHEN MATCHED THEN
 UPDATE SET
 target.avg_reading = ROUND((target.avg_reading + source.avg_reading) / 2.0, 2),
 target.max_reading = CASE
 WHEN source.max_reading > target.max_reading
 THEN source.max_reading
 ELSE target.max_reading
 END,
 target.sample_count = target.sample_count + source.sample_count
 WHEN NOT MATCHED THEN
 INSERT (location_key, pollutant_key, reading_hour, avg_reading, max_reading, sample_count)
 VALUES (source.location_key, source.pollutant_key, source.reading_hour, source.avg_reading, source.max_reading, source.samp -- 3. Log Audit & Clean Staging
 INSERT INTO etl_audit_log (rows_staged, rows_upserted) VALUES (@staged, @@ROWCOUNT);
 TRUNCATE TABLE stg_air_quality;
END;



---Test Code for Enrivirnment

CREATE OR ALTER PROCEDURE sp_upsert_air_quality_dw
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @staged INT = (SELECT COUNT(*) FROM stg_air_quality);

    ;WITH HourlyRollup AS (
        SELECT
            l.location_key,
            p.pollutant_key,
            DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0) AS reading_hour,
            ROUND(AVG(s.reading_value), 2) AS avg_reading,
            ROUND(MAX(s.reading_value), 2) AS max_reading,
            COUNT(*) AS sample_count
        FROM stg_air_quality s
        JOIN dim_location l ON s.location_id = l.location_id
        JOIN dim_pollutant p ON s.parameter_code = p.parameter_code
        GROUP BY
            l.location_key,
            p.pollutant_key,
            DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0)
    )
    MERGE fact_air_quality AS target
    USING HourlyRollup AS source
        ON target.location_key = source.location_key
        AND target.pollutant_key = source.pollutant_key
        AND target.reading_hour = source.reading_hour
    WHEN MATCHED THEN
        UPDATE SET
            target.avg_reading = ROUND((target.avg_reading + source.avg_reading) / 2.0, 2),
            target.max_reading = CASE
                WHEN source.max_reading > target.max_reading
                THEN source.max_reading
                ELSE target.max_reading
            END,
            target.sample_count = target.sample_count + source.sample_count
    WHEN NOT MATCHED THEN
        INSERT (location_key, pollutant_key, reading_hour, avg_reading, max_reading, sample_count)
        VALUES (source.location_key, source.pollutant_key, source.reading_hour, source.avg_reading, source.max_reading, source.sample_count);

    -- 3. Log Audit & Clean Staging
    INSERT INTO etl_audit_log (rows_staged, rows_upserted)
    VALUES (@staged, @@ROWCOUNT);

    TRUNCATE TABLE stg_air_quality;
END;


---Connecting PowerBI to Source
USE AirQualityDW;

CREATE OR ALTER VIEW vw_air_quality_analytics AS
SELECT 
    f.reading_hour,
    CAST(f.reading_hour AS DATE) AS reading_date,
    DATEPART(HOUR, f.reading_hour) AS hour_of_day,
    CASE 
        WHEN DATEPART(HOUR, f.reading_hour) BETWEEN 8 AND 11 THEN 'Morning Rush'
        WHEN DATEPART(HOUR, f.reading_hour) BETWEEN 18 AND 22 THEN 'Evening Rush'
        ELSE 'Off-Peak'
    END AS traffic_window,
    l.city,
    l.location_name,
    l.latitude,
    l.longitude,
    p.parameter_code,
    p.pollutant_name,
    f.avg_reading,
    f.max_reading,
    p.who_safe_limit,
    CASE WHEN f.avg_reading > p.who_safe_limit THEN 1 ELSE 0 END AS is_who_breach,
    -- Hour-over-Hour Spike using LAG()
    ROUND(f.avg_reading - LAG(f.avg_reading) OVER (
        PARTITION BY l.location_key, p.pollutant_key ORDER BY f.reading_hour
    ), 2) AS hourly_change,
    -- 3-Hour Rolling Average
    ROUND(AVG(f.avg_reading) OVER (
        PARTITION BY l.location_key, p.pollutant_key 
        ORDER BY f.reading_hour ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
    ), 2) AS rolling_3hr_avg
FROM fact_air_quality f
JOIN dim_location l ON f.location_key = l.location_key
JOIN dim_pollutant p ON f.pollutant_key = p.pollutant_key;

EXEC sp_upsert_air_quality_dw;
SELECT * FROM vw_air_quality_analytics;
USE master;
CREATE LOGIN aqi_user WITH PASSWORD = 'StrongPassword@123';
USE AirQualityDW;
CREATE USER aqi_user FOR LOGIN aqi_user;
ALTER ROLE db_owner ADD MEMBER aqi_user;





USE master;
EXEC xp_instance_regwrite 
    N'HKEY_LOCAL_MACHINE', 
    N'Software\Microsoft\MSSQLServer\MSSQLServer', 
    N'LoginMode', 
    REG_DWORD, 
    2;

IF NOT EXISTS (SELECT * FROM sys.server_principals WHERE name = 'aqi_user')
BEGIN
    CREATE LOGIN aqi_user WITH PASSWORD = 'StrongPassword@123';
END;

USE AirQualityDW;
IF NOT EXISTS (SELECT * FROM sys.database_principals WHERE name = 'aqi_user')
BEGIN
    CREATE USER aqi_user FOR LOGIN aqi_user;
    ALTER ROLE db_owner ADD MEMBER aqi_user;
END;


EXEC sp_upsert_air_quality_dw;

SELECT * FROM vw_air_quality_analytics;

SELECT * FROM etl_audit_log;

USE AirQualityDW;
EXEC sp_upsert_air_quality_dw;
SELECT * FROM vw_air_quality_analytics;

SELECT @@SERVERNAME AS ServerName, DB_NAME() AS DatabaseName;



SELECT * FROM etl_audit_log;
SELECT COUNT(*) AS stg_count FROM stg_air_quality;


USE AirQualityDW;


CREATE OR ALTER PROCEDURE sp_upsert_air_quality_dw
AS
BEGIN
    SET NOCOUNT ON;
END
    DECLARE @staged INT = (SELECT COUNT(*) FROM stg_air_quality);

    -- 1. Upsert New Stations into dim_location
    MERGE dim_location AS target
    USING (
        SELECT DISTINCT location_id, location_name, city, latitude, longitude
        FROM stg_air_quality
    ) AS source
    ON target.location_id = source.location_id
    WHEN NOT MATCHED THEN
        INSERT (location_id, location_name, city, latitude, longitude)
        VALUES (source.location_id, source.location_name, source.city, source.latitude, source.longitude);

    -- 2. Aggregate & Upsert Hourly Fact Records
    WITH HourlyRollup AS (
        SELECT 
            l.location_key,
            p.pollutant_key,
            DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0) AS reading_hour,
            ROUND(AVG(s.reading_value), 2) AS avg_reading,
            ROUND(MAX(s.reading_value), 2) AS max_reading,
            COUNT(*) AS sample_count
        FROM stg_air_quality s
        JOIN dim_location l ON s.location_id = l.location_id
        JOIN dim_pollutant p ON s.parameter_code = p.parameter_code
        GROUP BY l.location_key, p.pollutant_key, DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0)
    )
    MERGE fact_air_quality AS target
    USING HourlyRollup AS source
    ON target.location_key = source.location_key
       AND target.pollutant_key = source.pollutant_key
       AND target.reading_hour = source.reading_hour
    WHEN MATCHED THEN
        UPDATE SET 
            target.avg_reading = ROUND((target.avg_reading + source.avg_reading) / 2.0, 2),
            target.max_reading = CASE WHEN source.max_reading > target.max_reading THEN source.max_reading ELSE target.max_reading END,
            target.sample_count = target.sample_count + source.sample_count
    WHEN NOT MATCHED THEN
        INSERT (location_key, pollutant_key, reading_hour, avg_reading, max_reading, sample_count)
        VALUES (source.location_key, source.pollutant_key, source.reading_hour, source.avg_reading, source.max_reading, source.sample_count);

    -- 3. Log Audit & Clean Staging
    INSERT INTO etl_audit_log (rows_staged, rows_upserted) VALUES (@staged, @@ROWCOUNT);
    TRUNCATE TABLE stg_air_quality;
END;


EXEC sp_upsert_air_quality_dw;
SELECT * FROM vw_air_quality_analytics;


USE AirQualityDW;
EXEC sp_upsert_air_quality_dw;
SELECT * FROM vw_air_quality_analytics;



USE AirQualityDW;
SELECT 'stg_air_quality' AS tbl, COUNT(*) AS cnt FROM stg_air_quality
UNION ALL SELECT 'dim_location', COUNT(*) FROM dim_location
UNION ALL SELECT 'dim_pollutant', COUNT(*) FROM dim_pollutant
UNION ALL SELECT 'fact_air_quality', COUNT(*) FROM fact_air_quality;

SELECT TOP 5 * FROM etl_audit_log ORDER BY audit_id DESC;


USE AirQualityDW;


UPDATE dim_pollutant SET parameter_code = LOWER(LTRIM(RTRIM(parameter_code)));


CREATE OR ALTER PROCEDURE sp_upsert_air_quality_dw
AS
BEGIN
    SET NOCOUNT ON;
end
DECLARE @staged INT = (SELECT COUNT(*) FROM stg_air_quality);

    MERGE dim_location AS target
    USING (
        SELECT DISTINCT location_id, location_name, city, latitude, longitude
        FROM stg_air_quality
    ) AS source
    ON target.location_id = source.location_id
    WHEN NOT MATCHED THEN
        INSERT (location_id, location_name, city, latitude, longitude)
        VALUES (source.location_id, source.location_name, source.city, source.latitude, source.longitude);

    WITH HourlyRollup AS (
        SELECT 
            l.location_key,
            p.pollutant_key,
            DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0) AS reading_hour,
            ROUND(AVG(s.reading_value), 2) AS avg_reading,
            ROUND(MAX(s.reading_value), 2) AS max_reading,
            COUNT(*) AS sample_count
        FROM stg_air_quality s
        JOIN dim_location l ON s.location_id = l.location_id
        JOIN dim_pollutant p ON LOWER(LTRIM(RTRIM(s.parameter_code))) = LOWER(LTRIM(RTRIM(p.parameter_code)))
        GROUP BY l.location_key, p.pollutant_key, DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0)
    )
    MERGE fact_air_quality AS target
    USING HourlyRollup AS source
    ON target.location_key = source.location_key
       AND target.pollutant_key = source.pollutant_key
       AND target.reading_hour = source.reading_hour
    WHEN MATCHED THEN
        UPDATE SET 
            target.avg_reading = ROUND((target.avg_reading + source.avg_reading) / 2.0, 2),
            target.max_reading = CASE WHEN source.max_reading > target.max_reading THEN source.max_reading ELSE target.max_reading END,
            target.sample_count = target.sample_count + source.sample_count
    WHEN NOT MATCHED THEN
        INSERT (location_key, pollutant_key, reading_hour, avg_reading, max_reading, sample_count)
        VALUES (source.location_key, source.pollutant_key, source.reading_hour, source.avg_reading, source.max_reading, source.sample_count);

    INSERT INTO etl_audit_log (rows_staged, rows_upserted) VALUES (@staged, @@ROWCOUNT);
    TRUNCATE TABLE stg_air_quality;
END;




USE AirQualityDW;


CREATE OR ALTER PROCEDURE sp_upsert_air_quality_dw
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @staged INT = (SELECT COUNT(*) FROM stg_air_quality);

    MERGE dim_location AS target
    USING (
        SELECT DISTINCT location_id, location_name, city, latitude, longitude
        FROM stg_air_quality
    ) AS source
    ON target.location_id = source.location_id
    WHEN NOT MATCHED THEN
        INSERT (location_id, location_name, city, latitude, longitude)
        VALUES (source.location_id, source.location_name, source.city, source.latitude, source.longitude);

    WITH HourlyRollup AS (
        SELECT 
            l.location_key,
            p.pollutant_key,
            DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0) AS reading_hour,
            ROUND(AVG(s.reading_value), 2) AS avg_reading,
            ROUND(MAX(s.reading_value), 2) AS max_reading,
            COUNT(*) AS sample_count
        FROM stg_air_quality s
        JOIN dim_location l ON s.location_id = l.location_id
        JOIN dim_pollutant p ON LOWER(LTRIM(RTRIM(s.parameter_code))) = LOWER(LTRIM(RTRIM(p.parameter_code)))
        GROUP BY l.location_key, p.pollutant_key, DATEADD(HOUR, DATEDIFF(HOUR, 0, s.measured_at_ist), 0)
    )
    MERGE fact_air_quality AS target
    USING HourlyRollup AS source
    ON target.location_key = source.location_key
       AND target.pollutant_key = source.pollutant_key
       AND target.reading_hour = source.reading_hour
    WHEN MATCHED THEN
        UPDATE SET 
            target.avg_reading = ROUND((target.avg_reading + source.avg_reading) / 2.0, 2),
            target.max_reading = CASE WHEN source.max_reading > target.max_reading THEN source.max_reading ELSE target.max_reading END,
            target.sample_count = target.sample_count + source.sample_count
    WHEN NOT MATCHED THEN
        INSERT (location_key, pollutant_key, reading_hour, avg_reading, max_reading, sample_count)
        VALUES (source.location_key, source.pollutant_key, source.reading_hour, source.avg_reading, source.max_reading, source.sample_count);

    INSERT INTO etl_audit_log (rows_staged, rows_upserted) VALUES (@staged, @@ROWCOUNT);
    TRUNCATE TABLE stg_air_quality;
END;

EXEC sp_upsert_air_quality_dw;
SELECT * FROM vw_air_quality_analytics;
