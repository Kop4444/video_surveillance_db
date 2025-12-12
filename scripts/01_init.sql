-- ============================================
-- 1. СОЗДАНИЕ ТАБЛИЦ
-- ============================================

-- 1.1 Таблица локаций (площадок)
CREATE TABLE IF NOT EXISTS locations (
    location_id SERIAL PRIMARY KEY,
    area_code VARCHAR(20) NOT NULL,
    camera_number_on_site VARCHAR(10),
    address TEXT NOT NULL,
    gps_coordinates POINT NOT NULL,
    location_description TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(area_code, camera_number_on_site)
);

-- 1.2 Таблица камер
CREATE TABLE IF NOT EXISTS cameras (
    camera_id SERIAL PRIMARY KEY,
    location_id INTEGER NOT NULL REFERENCES locations(location_id) ON DELETE CASCADE,
    installation_type VARCHAR(50) CHECK (installation_type IN ('mass_gathering', 'traffic_monitoring', 'other')),
    camera_model VARCHAR(100) NOT NULL,
    manufacturer VARCHAR(100) NOT NULL,
    camera_type VARCHAR(20) CHECK (camera_type IN ('dome', 'stationary', 'ptz', 'bullet')),
    resolution VARCHAR(20),
    view_angle VARCHAR(20),
    ip_address INET NOT NULL UNIQUE,
    subnet_mask INET,
    gateway INET,
    mac_address MACADDR UNIQUE,
    main_stream_resolution VARCHAR(50),
    main_stream_fps INTEGER CHECK (main_stream_fps BETWEEN 1 AND 60),
    gov VARCHAR(10),
    video_compression_format VARCHAR(20),
    video_compression_profile VARCHAR(20),
    secondary_stream_settings JSONB,
    firmware_version VARCHAR(50),
    serial_number VARCHAR(100) UNIQUE NOT NULL,
    status VARCHAR(10) DEFAULT 'offline' CHECK (status IN ('online', 'offline', 'maintenance')),
    installation_date DATE DEFAULT CURRENT_DATE,
    last_maintenance_date DATE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- 1.3 Таблица техобслуживания
CREATE TABLE IF NOT EXISTS maintenances (
    maintenance_id SERIAL PRIMARY KEY,
    camera_id INTEGER NOT NULL REFERENCES cameras(camera_id) ON DELETE CASCADE,
    maintenance_date DATE NOT NULL DEFAULT CURRENT_DATE,
    maintenance_type VARCHAR(50) CHECK (maintenance_type IN ('scheduled', 'emergency', 'upgrade')),
    description TEXT,
    technician VARCHAR(100),
    next_maintenance_date DATE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- 1.4 Таблица инцидентов (основная, партицированная)
CREATE TABLE IF NOT EXISTS incidents (
    incident_id SERIAL,
    camera_id INTEGER NOT NULL REFERENCES cameras(camera_id) ON DELETE CASCADE,
    incident_type VARCHAR(50) NOT NULL,
    start_time TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    end_time TIMESTAMP,
    duration INTERVAL GENERATED ALWAYS AS (end_time - start_time) STORED,
    description TEXT,
    severity VARCHAR(20) CHECK (severity IN ('low', 'medium', 'high', 'critical')),
    resolved BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (incident_id, start_time)
) PARTITION BY RANGE (start_time);

-- 1.5 Таблица-архив для инцидентов старше 1 года
CREATE TABLE IF NOT EXISTS archived_incidents (
    LIKE incidents INCLUDING ALL
);

-- 1.6 Таблица аудита доступа
CREATE TABLE IF NOT EXISTS audit_logs (
    audit_id SERIAL PRIMARY KEY,
    table_name VARCHAR(100),
    operation VARCHAR(10) CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE', 'SELECT')),
    old_values JSONB,
    new_values JSONB,
    changed_by VARCHAR(100),
    changed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- 2. СОЗДАНИЕ ПАРТИЦИЙ ДЛЯ ИНЦИДЕНТОВ
-- ============================================
-- Партиции на каждый месяц для 2024 года
CREATE TABLE incidents_y2024m01 PARTITION OF incidents
    FOR VALUES FROM ('2024-01-01') TO ('2024-02-01');

CREATE TABLE incidents_y2024m02 PARTITION OF incidents
    FOR VALUES FROM ('2024-02-01') TO ('2024-03-01');

CREATE TABLE incidents_y2024m03 PARTITION OF incidents
    FOR VALUES FROM ('2024-03-01') TO ('2024-04-01');

-- ============================================
-- 3. ИНДЕКСЫ ДЛЯ УСКОРЕНИЯ ПОИСКА
-- ============================================
CREATE INDEX idx_cameras_location_id ON cameras(location_id);
CREATE INDEX idx_cameras_status ON cameras(status);
CREATE INDEX idx_cameras_ip ON cameras(ip_address);
CREATE INDEX idx_cameras_serial ON cameras(serial_number);
CREATE INDEX idx_incidents_camera_id ON incidents(camera_id);
CREATE INDEX idx_incidents_start_time ON incidents(start_time);
CREATE INDEX idx_incidents_type ON incidents(incident_type);
CREATE INDEX idx_maintenances_camera_id ON maintenances(camera_id);
CREATE INDEX idx_maintenances_date ON maintenances(maintenance_date);
CREATE INDEX idx_locations_gps ON locations USING GIST(gps_coordinates);

-- ============================================
-- 4. ПРЕДСТАВЛЕНИЯ (VIEWS)
-- ============================================
-- 4.1 Сводка по камерам с локациями
CREATE OR REPLACE VIEW cameras_summary AS
SELECT 
    c.camera_id,
    c.serial_number,
    c.camera_model,
    c.manufacturer,
    c.status,
    l.address,
    l.gps_coordinates,
    c.installation_date,
    c.last_maintenance_date
FROM cameras c
JOIN locations l ON c.location_id = l.location_id;

-- 4.2 Камеры без ТО более 6 месяцев
CREATE OR REPLACE VIEW cameras_due_maintenance AS
SELECT 
    c.camera_id,
    c.serial_number,
    c.camera_model,
    c.last_maintenance_date,
    (CURRENT_DATE - c.last_maintenance_date) AS days_since_maintenance
FROM cameras c
WHERE c.last_maintenance_date IS NULL 
   OR c.last_maintenance_date < CURRENT_DATE - INTERVAL '6 months';

-- 4.3 Камеры со статусом offline более 24 часов
CREATE OR REPLACE VIEW cameras_offline_24h AS
SELECT 
    camera_id,
    serial_number,
    status,
    updated_at,
    EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - updated_at)) / 3600 AS hours_offline
FROM cameras
WHERE status = 'offline' 
  AND updated_at < CURRENT_TIMESTAMP - INTERVAL '24 hours';

-- ============================================
-- 5. ТРИГГЕРЫ
-- ============================================
-- 5.1 Триггер для обновления updated_at
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_cameras_updated_at
BEFORE UPDATE ON cameras
FOR EACH ROW
EXECUTE FUNCTION update_updated_at_column();

-- 5.2 Триггер для логирования изменений IP
CREATE OR REPLACE FUNCTION log_ip_change()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.ip_address IS DISTINCT FROM NEW.ip_address THEN
        INSERT INTO audit_logs (table_name, operation, old_values, new_values, changed_by)
        VALUES ('cameras', 'UPDATE', 
                jsonb_build_object('ip_address', OLD.ip_address),
                jsonb_build_object('ip_address', NEW.ip_address),
                current_user);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER log_ip_change_trigger
AFTER UPDATE ON cameras
FOR EACH ROW
EXECUTE FUNCTION log_ip_change();