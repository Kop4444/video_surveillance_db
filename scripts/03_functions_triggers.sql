-- ============================================
-- 1. ФУНКЦИЯ И ТРИГГЕР ДЛЯ АРХИВАЦИИ ИНЦИДЕНТОВ
-- ============================================
-- Функция для переноса инцидентов старше 1 года в архив
CREATE OR REPLACE FUNCTION archive_old_incidents()
RETURNS void AS $$
BEGIN
    INSERT INTO archived_incidents
    SELECT * FROM incidents 
    WHERE start_time < CURRENT_DATE - INTERVAL '1 year';
    
    DELETE FROM incidents 
    WHERE start_time < CURRENT_DATE - INTERVAL '1 year';
END;
$$ LANGUAGE plpgsql;

-- Триггерная функция для автоматической архивации
CREATE OR REPLACE FUNCTION check_and_archive_incidents()
RETURNS TRIGGER AS $$
BEGIN
    -- Если инцидент старше года при вставке (маловероятно, но на всякий случай)
    IF NEW.start_time < CURRENT_DATE - INTERVAL '1 year' THEN
        INSERT INTO archived_incidents VALUES (NEW.*);
        RETURN NULL; -- Отменяем вставку в основную таблицу
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Триггер на вставку в incidents
CREATE TRIGGER archive_old_on_insert
BEFORE INSERT ON incidents
FOR EACH ROW
EXECUTE FUNCTION check_and_archive_incidents();

-- ============================================
-- 2. ФУНКЦИЯ И ТРИГГЕР ДЛЯ СМЕНЫ СТАТУСА КАМЕРЫ
-- ============================================
-- При регистрации инцидента меняем статус камеры на 'maintenance'
CREATE OR REPLACE FUNCTION update_camera_status_on_incident()
RETURNS TRIGGER AS $$
BEGIN
    UPDATE cameras 
    SET status = 'maintenance', 
        updated_at = CURRENT_TIMESTAMP
    WHERE camera_id = NEW.camera_id;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER camera_status_on_incident
AFTER INSERT ON incidents
FOR EACH ROW
EXECUTE FUNCTION update_camera_status_on_incident();

-- ============================================
-- 3. ФУНКЦИЯ ДЛЯ ПРОВЕРКИ КОРРЕКТНОСТИ IP-АДРЕСА
-- ============================================
CREATE OR REPLACE FUNCTION validate_ip_address(ip INET)
RETURNS BOOLEAN AS $$
BEGIN
    -- Проверка, что IP не в диапазоне зарезервированных адресов
    IF ip <<= '0.0.0.0/8' OR 
       ip <<= '10.0.0.0/8' OR 
       ip <<= '127.0.0.0/8' OR 
       ip <<= '169.254.0.0/16' OR 
       ip <<= '172.16.0.0/12' OR 
       ip <<= '192.168.0.0/16' OR 
       ip <<= '224.0.0.0/4' THEN
        RETURN FALSE; -- Это частный или зарезервированный адрес
    END IF;
    
    RETURN TRUE;
END;
$$ LANGUAGE plpgsql;

-- Добавляем CHECK ограничение через триггер
CREATE OR REPLACE FUNCTION check_ip_validity()
RETURNS TRIGGER AS $$
BEGIN
    IF NOT validate_ip_address(NEW.ip_address) THEN
        RAISE EXCEPTION 'IP-адрес % является частным или зарезервированным', NEW.ip_address;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER validate_ip_trigger
BEFORE INSERT OR UPDATE ON cameras
FOR EACH ROW
EXECUTE FUNCTION check_ip_validity();

-- ============================================
-- 4. ФУНКЦИЯ ДЛЯ ШИФРОВАНИЯ ДАННЫХ
-- ============================================
-- Установите расширение pgcrypto если ещё не установлено
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Функция для шифрования GPS координат
CREATE OR REPLACE FUNCTION encrypt_gps(point_coordinates POINT, secret_key TEXT)
RETURNS BYTEA AS $$
BEGIN
    RETURN pgp_sym_encrypt(point_coordinates::TEXT, secret_key);
END;
$$ LANGUAGE plpgsql;

-- Функция для дешифрования GPS координат
CREATE OR REPLACE FUNCTION decrypt_gps(encrypted_data BYTEA, secret_key TEXT)
RETURNS POINT AS $$
BEGIN
    RETURN pgp_sym_decrypt(encrypted_data, secret_key)::POINT;
END;
$$ LANGUAGE plpgsql;

-- ============================================
-- 5. ФУНКЦИЯ ДЛЯ МАСКИРОВАНИЯ IP-АДРЕСОВ В ОТЧЁТАХ
-- ============================================
CREATE OR REPLACE FUNCTION mask_ip_address(ip INET)
RETURNS TEXT AS $$
BEGIN
    RETURN host(ip)::TEXT;
    -- Для полного маскирования можно использовать:
    -- RETURN regexp_replace(host(ip)::TEXT, '\.[0-9]+$', '.XXX');
END;
$$ LANGUAGE plpgsql;

-- ============================================
-- 6. ТРИГГЕР ДЛЯ АУДИТА ДОСТУПА К КРИТИЧНЫМ ТАБЛИЦАМ
-- ============================================
CREATE OR REPLACE FUNCTION audit_critical_tables()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO audit_logs (table_name, operation, new_values, changed_by)
        VALUES (TG_TABLE_NAME, TG_OP, row_to_json(NEW), current_user);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO audit_logs (table_name, operation, old_values, new_values, changed_by)
        VALUES (TG_TABLE_NAME, TG_OP, row_to_json(OLD), row_to_json(NEW), current_user);
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO audit_logs (table_name, operation, old_values, changed_by)
        VALUES (TG_TABLE_NAME, TG_OP, row_to_json(OLD), current_user);
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- Создаём триггеры для критичных таблиц
CREATE TRIGGER audit_cameras_trigger
AFTER INSERT OR UPDATE OR DELETE ON cameras
FOR EACH ROW
EXECUTE FUNCTION audit_critical_tables();

CREATE TRIGGER audit_incidents_trigger
AFTER INSERT OR UPDATE OR DELETE ON incidents
FOR EACH ROW
EXECUTE FUNCTION audit_critical_tables();