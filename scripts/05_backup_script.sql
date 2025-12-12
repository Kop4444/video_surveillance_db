-- ============================================
-- 1. ФУНКЦИЯ ДЛЯ СОЗДАНИЯ РЕЗЕРВНОЙ КОПИИ
-- ============================================

CREATE OR REPLACE FUNCTION create_backup()
RETURNS TEXT AS $$
DECLARE
    backup_name TEXT;
    backup_path TEXT;
BEGIN
    -- Генерируем имя файла с датой и временем
    backup_name := 'backup_' || to_char(CURRENT_TIMESTAMP, 'YYYY-MM-DD_HH24MI') || '.sql';
    backup_path := '/backup/' || backup_name;
    
    -- Выполняем команду pg_dump через shell
    EXECUTE 'pg_dump -U admin -d video_surveillance -F c -b -v -f ' || backup_path;
    
    -- Архивируем старые инциденты перед бэкапом
    PERFORM archive_old_incidents();
    
    RETURN 'Backup created: ' || backup_name;
EXCEPTION
    WHEN OTHERS THEN
        RETURN 'Backup failed: ' || SQLERRM;
END;
$$ LANGUAGE plpgsql;

-- ============================================
-- 2. ФУНКЦИЯ ДЛЯ ЭКСПОРТА ДАННЫХ В CSV
-- ============================================

CREATE OR REPLACE FUNCTION export_table_to_csv(table_name TEXT, condition TEXT DEFAULT '')
RETURNS TEXT AS $$
DECLARE
    export_path TEXT;
    query TEXT;
BEGIN
    export_path := '/backup/export_' || table_name || '_' || 
                   to_char(CURRENT_TIMESTAMP, 'YYYY-MM-DD') || '.csv';
    
    query := 'COPY (SELECT * FROM ' || table_name;
    
    IF condition != '' THEN
        query := query || ' WHERE ' || condition;
    END IF;
    
    query := query || ') TO ''' || export_path || ''' WITH CSV HEADER DELIMITER '','';';
    
    EXECUTE query;
    
    RETURN 'Export completed: ' || export_path;
END;
$$ LANGUAGE plpgsql;

-- ============================================
-- 3. ПРИМЕРЫ ИСПОЛЬЗОВАНИЯ
-- ============================================

-- Создать полный бэкап
-- SELECT create_backup();

-- Экспортировать инциденты за последний месяц
-- SELECT export_table_to_csv('incidents', 'start_time >= CURRENT_DATE - INTERVAL ''1 month''');

-- Экспортировать камеры со статусом offline
-- SELECT export_table_to_csv('cameras', 'status = ''offline''');