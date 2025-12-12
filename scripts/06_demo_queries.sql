-- ============================================
-- 1. ОСНОВНЫЕ ЗАПРОСЫ ДЛЯ МОНИТОРИНГА
-- ============================================

-- 1.1 Список камер со статусом offline более 24 часов
SELECT 
    camera_id,
    serial_number,
    camera_model,
    status,
    updated_at,
    EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - updated_at))/3600 AS hours_offline
FROM cameras
WHERE status = 'offline' 
  AND updated_at < CURRENT_TIMESTAMP - INTERVAL '24 hours'
ORDER BY hours_offline DESC;

-- 1.2 Камеры, не проходившие ТО более 6 месяцев
SELECT 
    c.camera_id,
    c.serial_number,
    c.camera_model,
    c.last_maintenance_date,
    c.installation_date,
    l.address,
    (CURRENT_DATE - c.last_maintenance_date) AS days_without_maintenance
FROM cameras c
JOIN locations l ON c.location_id = l.location_id
WHERE c.last_maintenance_date IS NULL 
   OR c.last_maintenance_date < CURRENT_DATE - INTERVAL '6 months'
ORDER BY days_without_maintenance DESC NULLS FIRST;

-- 1.3 ТОП-10 камер по количеству инцидентов за месяц
SELECT * FROM top_10_cameras_monthly_incidents;

-- ============================================
-- 2. СТАТИСТИЧЕСКИЕ ЗАПРОСЫ
-- ============================================

-- 2.1 Общая статистика по камерам
SELECT 
    COUNT(*) AS total_cameras,
    SUM(CASE WHEN status = 'online' THEN 1 ELSE 0 END) AS online_count,
    SUM(CASE WHEN status = 'offline' THEN 1 ELSE 0 END) AS offline_count,
    SUM(CASE WHEN status = 'maintenance' THEN 1 ELSE 0 END) AS maintenance_count,
    ROUND(100.0 * SUM(CASE WHEN status = 'online' THEN 1 ELSE 0 END) / COUNT(*), 2) AS availability_percent
FROM cameras;

-- 2.2 Распределение камер по типам
SELECT 
    camera_type,
    COUNT(*) AS count,
    ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM cameras), 2) AS percentage
FROM cameras
GROUP BY camera_type
ORDER BY count DESC;

-- 2.3 Инциденты по типам и степени серьёзности
SELECT 
    incident_type,
    severity,
    COUNT(*) AS incident_count,
    AVG(EXTRACT(EPOCH FROM duration)/60) AS avg_duration_minutes
FROM incidents
GROUP BY incident_type, severity
ORDER BY incident_count DESC;

-- ============================================
-- 3. ЗАПРОСЫ ДЛЯ ОПЕРАТИВНОГО РЕАГИРОВАНИЯ
-- ============================================

-- 3.1 Активные инциденты (не разрешённые)
SELECT 
    i.incident_id,
    i.incident_type,
    i.start_time,
    i.duration,
    i.severity,
    c.serial_number,
    c.camera_model,
    l.address
FROM incidents i
JOIN cameras c ON i.camera_id = c.camera_id
JOIN locations l ON c.location_id = l.location_id
WHERE i.resolved = FALSE
ORDER BY i.severity DESC, i.start_time DESC;

-- 3.2 Камеры требующие срочного внимания
SELECT 
    c.camera_id,
    c.serial_number,
    c.status,
    CASE 
        WHEN c.status = 'offline' AND c.updated_at < CURRENT_TIMESTAMP - INTERVAL '24 hours' THEN 'CRITICAL: Offline >24h'
        WHEN c.last_maintenance_date < CURRENT_DATE - INTERVAL '6 months' THEN 'WARNING: No maintenance >6mo'
        WHEN EXISTS (SELECT 1 FROM incidents i WHERE i.camera_id = c.camera_id AND i.resolved = FALSE) THEN 'WARNING: Active incident'
        ELSE 'OK'
    END AS alert_level,
    l.address
FROM cameras c
JOIN locations l ON c.location_id = l.location_id
WHERE c.status != 'online' 
   OR c.last_maintenance_date < CURRENT_DATE - INTERVAL '6 months'
   OR EXISTS (SELECT 1 FROM incidents i WHERE i.camera_id = c.camera_id AND i.resolved = FALSE)
ORDER BY 
    CASE 
        WHEN c.status = 'offline' AND c.updated_at < CURRENT_TIMESTAMP - INTERVAL '24 hours' THEN 1
        WHEN EXISTS (SELECT 1 FROM incidents i WHERE i.camera_id = c.camera_id AND i.resolved = FALSE) THEN 2
        WHEN c.last_maintenance_date < CURRENT_DATE - INTERVAL '6 months' THEN 3
        ELSE 4
    END;

-- ============================================
-- 4. ЗАПРОСЫ С ИСПОЛЬЗОВАНИЕМ ПРЕДСТАВЛЕНИЙ
-- ============================================

-- 4.1 Использование представлений
SELECT * FROM cameras_summary LIMIT 5;
SELECT * FROM cameras_due_maintenance;
SELECT * FROM cameras_offline_24h;
SELECT * FROM incident_type_statistics;
SELECT * FROM monthly_incident_report;

-- 4.2 Отчёты с маскированными данными
SELECT * FROM masked_cameras_report WHERE status = 'online';
SELECT * FROM masked_locations_report;

-- ============================================
-- 5. ТЕСТИРОВАНИЕ ФУНКЦИЙ И ТРИГГЕРОВ
-- ============================================

-- 5.1 Тест триггера смены статуса при инциденте
-- Сначала посмотрим текущий статус камеры с ID 1
SELECT camera_id, serial_number, status FROM cameras WHERE camera_id = 1;

-- Добавим новый инцидент
INSERT INTO incidents (camera_id, incident_type, start_time, end_time, description, severity)
VALUES (1, 'тестовый инцидент', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '5 minutes', 'Тест триггера', 'low');

-- Проверим, изменился ли статус
SELECT camera_id, serial_number, status, updated_at FROM cameras WHERE camera_id = 1;

-- 5.2 Тест валидации IP-адреса
-- Попробуем вставить камеру с частным IP (должна быть ошибка)
-- INSERT INTO cameras (location_id, camera_model, manufacturer, ip_address, serial_number)
-- VALUES (1, 'Test Model', 'Test Man', '192.168.0.100', 'TEST-001');

-- 5.3 Тест архивации
-- Проверим количество записей до архивации
SELECT COUNT(*) AS current_incidents FROM incidents;
SELECT COUNT(*) AS archived_incidents FROM archived_incidents;

-- Выполним архивацию вручную
SELECT archive_old_incidents();

-- Проверим снова
SELECT COUNT(*) AS current_incidents FROM incidents;
SELECT COUNT(*) AS archived_incidents FROM archived_incidents;

-- ============================================
-- 6. ЗАПРОСЫ ДЛЯ АНАЛИЗА ПРОИЗВОДИТЕЛЬНОСТИ
-- ============================================

-- 6.1 Самые частые операции в аудит-логе
SELECT 
    table_name,
    operation,
    COUNT(*) AS operation_count,
    MIN(changed_at) AS first_operation,
    MAX(changed_at) AS last_operation
FROM audit_logs
GROUP BY table_name, operation
ORDER BY operation_count DESC;

-- 6.2 Среднее время разрешения инцидентов
SELECT 
    incident_type,
    COUNT(*) AS total,
    ROUND(AVG(EXTRACT(EPOCH FROM duration)/60), 2) AS avg_minutes,
    ROUND(MIN(EXTRACT(EPOCH FROM duration)/60), 2) AS min_minutes,
    ROUND(MAX(EXTRACT(EPOCH FROM duration)/60), 2) AS max_minutes
FROM incidents
WHERE resolved = TRUE
GROUP BY incident_type
ORDER BY avg_minutes DESC;

-- 6.3 Загруженность камер инцидентами
SELECT 
    c.camera_id,
    c.serial_number,
    c.camera_model,
    COUNT(i.incident_id) AS total_incidents,
    SUM(EXTRACT(EPOCH FROM i.duration)/3600) AS total_downtime_hours,
    ROUND(100.0 * SUM(EXTRACT(EPOCH FROM i.duration)) / 
          (EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - c.installation_date))), 3) AS downtime_percentage
FROM cameras c
LEFT JOIN incidents i ON c.camera_id = i.camera_id
GROUP BY c.camera_id, c.serial_number, c.camera_model, c.installation_date
HAVING COUNT(i.incident_id) > 0
ORDER BY total_downtime_hours DESC;