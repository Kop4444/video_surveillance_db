-- ============================================
-- 1. СОЗДАНИЕ РОЛЕЙ (ПОЛЬЗОВАТЕЛЕЙ) БАЗЫ ДАННЫХ
-- ============================================

-- 1.1 Роль sv_admin - полный доступ
CREATE ROLE sv_admin WITH 
    LOGIN 
    PASSWORD 'AdminSecurePass123!'
    SUPERUSER
    CREATEDB
    CREATEROLE;
COMMENT ON ROLE sv_admin IS 'Администратор системы видеонаблюдения';

-- 1.2 Роль sv_operator - оператор (чтение/запись, кроме удаления)
CREATE ROLE sv_operator WITH 
    LOGIN 
    PASSWORD 'OperatorPass456!';
    
GRANT CONNECT ON DATABASE video_surveillance TO sv_operator;
GRANT USAGE ON SCHEMA public TO sv_operator;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA public TO sv_operator;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO sv_operator;
REVOKE DELETE ON ALL TABLES IN SCHEMA public FROM sv_operator;
COMMENT ON ROLE sv_operator IS 'Оператор системы видеонаблюдения';

-- 1.3 Роль sv_engineer - инженер (доступ к камерам и ТО)
CREATE ROLE sv_engineer WITH 
    LOGIN 
    PASSWORD 'EngineerPass789!';
    
GRANT CONNECT ON DATABASE video_surveillance TO sv_engineer;
GRANT USAGE ON SCHEMA public TO sv_engineer;
GRANT SELECT, INSERT, UPDATE ON cameras, maintenances, incidents TO sv_engineer;
GRANT SELECT ON locations TO sv_engineer;
GRANT USAGE ON SEQUENCES cameras_camera_id_seq, maintenances_maintenance_id_seq, incidents_incident_id_seq TO sv_engineer;
COMMENT ON ROLE sv_engineer IS 'Инженер технической поддержки';

-- 1.4 Роль sv_report_user - только чтение для отчётов
CREATE ROLE sv_report_user WITH 
    LOGIN 
    PASSWORD 'ReportUserPass000!';
    
GRANT CONNECT ON DATABASE video_surveillance TO sv_report_user;
GRANT USAGE ON SCHEMA public TO sv_report_user;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO sv_report_user;
GRANT SELECT ON cameras_summary, cameras_due_maintenance, cameras_offline_24h TO sv_report_user;
COMMENT ON ROLE sv_report_user IS 'Пользователь для генерации отчётов';

-- ============================================
-- 2. ДОПОЛНИТЕЛЬНЫЕ ПРЕДСТАВЛЕНИЯ (VIEWS)
-- ============================================

-- 2.1 ТОП-10 камер по количеству инцидентов за текущий месяц
CREATE OR REPLACE VIEW top_10_cameras_monthly_incidents AS
SELECT 
    c.camera_id,
    c.serial_number,
    c.camera_model,
    l.address,
    COUNT(i.incident_id) AS incident_count,
    AVG(EXTRACT(EPOCH FROM i.duration)/60) AS avg_duration_minutes
FROM cameras c
JOIN locations l ON c.location_id = l.location_id
LEFT JOIN incidents i ON c.camera_id = i.camera_id
    AND i.start_time >= date_trunc('month', CURRENT_DATE)
    AND i.start_time < date_trunc('month', CURRENT_DATE) + INTERVAL '1 month'
GROUP BY c.camera_id, c.serial_number, c.camera_model, l.address
ORDER BY incident_count DESC
LIMIT 10;

-- 2.2 Статистика по типам инцидентов
CREATE OR REPLACE VIEW incident_type_statistics AS
SELECT 
    incident_type,
    COUNT(*) AS total_count,
    AVG(EXTRACT(EPOCH FROM duration)/60) AS avg_duration_minutes,
    MIN(start_time) AS first_occurrence,
    MAX(start_time) AS last_occurrence
FROM incidents
GROUP BY incident_type
ORDER BY total_count DESC;

-- 2.3 Ежемесячный отчёт по инцидентам
CREATE OR REPLACE VIEW monthly_incident_report AS
SELECT 
    DATE_TRUNC('month', start_time) AS month,
    COUNT(*) AS total_incidents,
    SUM(CASE WHEN severity = 'critical' THEN 1 ELSE 0 END) AS critical_count,
    SUM(CASE WHEN severity = 'high' THEN 1 ELSE 0 END) AS high_count,
    SUM(CASE WHEN resolved THEN 1 ELSE 0 END) AS resolved_count,
    AVG(EXTRACT(EPOCH FROM duration)/3600) AS avg_duration_hours
FROM incidents
GROUP BY DATE_TRUNC('month', start_time)
ORDER BY month DESC;

-- ============================================
-- 3. ПРЕДСТАВЛЕНИЯ С МАСКИРОВАННЫМИ ДАННЫМИ
-- ============================================

-- 3.1 Камеры с маскированными сетевыми настройками
CREATE OR REPLACE VIEW masked_cameras_report AS
SELECT 
    camera_id,
    serial_number,
    camera_model,
    manufacturer,
    status,
    mask_ip_address(ip_address) AS masked_ip,
    subnet_mask,
    gateway,
    overlay(mac_address::text with 'XX:XX:XX:' || substring(mac_address::text from 10 for 5)) as masked_mac
FROM cameras;

-- 3.2 Локации с маскированными координатами
CREATE OR REPLACE VIEW masked_locations_report AS
SELECT 
    location_id,
    area_code,
    address,
    -- Маскируем координаты (показываем только район)
    point(
        round((gps_coordinates[0] - 55.75) * 1000)/1000 + 55.75,
        round((gps_coordinates[1] - 37.6) * 1000)/1000 + 37.6
    ) AS approximate_location,
    location_description
FROM locations;