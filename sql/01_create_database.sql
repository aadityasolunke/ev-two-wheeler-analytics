/* =====================================================================
   01_create_database.sql   (SQL Server / T-SQL)
   Project : EV Two-Wheeler Sales Analytics
   Purpose : Create ONE database with three schemas (medallion layers):
               bronze = raw data, loaded as-is from sources
               silver = cleaned, typed, de-duplicated data
               gold   = star schema used by Power BI
   Run     : Once, in SSMS (open file -> Execute / F5).

   Why GO?
   GO is not SQL; it tells SSMS "send everything above as one batch".
   CREATE SCHEMA must be the only statement in its batch, and USE must
   finish before we create things inside the database.
   ===================================================================== */

USE master;
GO

IF DB_ID('EV_Analytics') IS NULL
    CREATE DATABASE EV_Analytics;
GO

USE EV_Analytics;
GO

-- EXEC('...') lets CREATE SCHEMA run inside an IF (otherwise it must stand alone)
IF SCHEMA_ID('bronze') IS NULL EXEC('CREATE SCHEMA bronze');
GO
IF SCHEMA_ID('silver') IS NULL EXEC('CREATE SCHEMA silver');
GO
IF SCHEMA_ID('gold')   IS NULL EXEC('CREATE SCHEMA gold');
GO

-- Check: should return bronze, gold, silver
SELECT name AS schema_name
FROM sys.schemas
WHERE name IN ('bronze', 'silver', 'gold');
