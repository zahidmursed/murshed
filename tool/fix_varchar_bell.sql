ALTER TABLE class_routine_time MODIFY COLUMN routine_bell varchar(50) NOT NULL DEFAULT '';
UPDATE class_routine_time SET routine_bell='৬ষ্ঠ ঘণ্টা ও ৭ম ঘণ্টা' WHERE id=21;
SELECT id, routine_bell FROM class_routine_time WHERE id IN (20,21,22);
