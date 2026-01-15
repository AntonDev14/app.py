import customtkinter as ctk
import json
import os
import shutil
import traceback
import getpass
import sys
from datetime import datetime
from tkinter import messagebox

# ==================================================
# CONFIGURACIÓN
# ==================================================
UNC_PATH = r"\\192.168.137.2\Reimage\GUIRjason\Surface Laptop 4"
JSON_FILE = "getUnitInfoResponse.json"
FULL_PATH = os.path.join(UNC_PATH, JSON_FILE)
BACKUP_DIR = os.path.join(UNC_PATH, "backup_json")

WAE_VALUE = "M1153926-001"
BAG_VALUE = "M1139721-001"

LOG_FILE = "app_debug_log.txt"
ICON_FILE = "animeico.ico"  # nombre del icono en la misma carpeta que el exe

# ==================================================
# HELPER: RUTA DE RECURSOS (para PyInstaller)
# ==================================================
def resource_path(relative_path):
    """
    Obtiene la ruta absoluta de un recurso, funciona tanto en desarrollo
    como en PyInstaller.
    """
    try:
        base_path = sys._MEIPASS  # carpeta temporal PyInstaller
    except Exception:
        base_path = os.path.abspath(".")
    return os.path.join(base_path, relative_path)

# ==================================================
# LOGGING
# ==================================================
def write_log(level, msg, exc=None):
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    user = getpass.getuser()
    entry = f"[{ts}] [{level}] [USER:{user}] {msg}\n"
    if exc:
        entry += "".join(traceback.format_exception(type(exc), exc, exc.__traceback__))
    with open(LOG_FILE, "a", encoding="utf-8") as f:  # aquí seguimos usando "a" para ir agregando logs durante la ejecución
        f.write(entry)

# ==================================================
# INICIO DE LA APP - limpiar logs previos
# ==================================================
# Esto borra el contenido del log al iniciar
with open(LOG_FILE, "w", encoding="utf-8") as f:
    f.write(f"[{datetime.now().strftime('%Y-%m-%d %H:%M:%S')}] [INFO] [USER:{getpass.getuser()}] Inicio de la aplicación. Log reiniciado.\n")

# ==================================================
# BACKUPS
# ==================================================
def ensure_backup_dir():
    os.makedirs(BACKUP_DIR, exist_ok=True)

def create_backup():
    ensure_backup_dir()
    backup_file = os.path.join(BACKUP_DIR, "getUnitInfoResponse.bak")
    shutil.copy2(FULL_PATH, backup_file)
    write_log("INFO", f"Backup creado (sobrescrito si existía): {backup_file}")

def restore_last_backup():
    backup_file = os.path.join(BACKUP_DIR, "getUnitInfoResponse.bak")
    if not os.path.exists(backup_file):
        raise FileNotFoundError("No hay backup disponible para restaurar")
    shutil.copy2(backup_file, FULL_PATH)
    write_log("INFO", f"Backup restaurado: {backup_file}")

# ==================================================
# JSON (ESCRITURA ATÓMICA)
# ==================================================
def load_json():
    if not os.path.exists(FULL_PATH):
        write_log("ERROR", f"Archivo no encontrado: {FULL_PATH}")
        raise FileNotFoundError(f"No se encuentra el archivo: {FULL_PATH}")
    with open(FULL_PATH, "r", encoding="utf-8") as f:
        return json.load(f)

def save_json(data):
    temp_file = FULL_PATH + ".tmp"
    with open(temp_file, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=4)
    with open(temp_file, "r", encoding="utf-8") as f:
        json.load(f)
    os.replace(temp_file, FULL_PATH)
    write_log("INFO", "Archivo JSON guardado de forma atómica y segura")

def get_image_item(data):
    iterable = data.get("data", [])
    for item in iterable:
        if isinstance(item, dict) and item.get("Name") == "Image":
            return item
    return None

# ==================================================
# UX HELPERS
# ==================================================
def set_status(text, color):
    status_label.configure(text=text, text_color=color)

def refresh_state():
    try:
        data = load_json()
        item = get_image_item(data)

        if item is None:
            set_status("Objeto 'Image' no encontrado en JSON", "#e74c3c")
            apply_button.configure(state="disabled")
            write_log("ERROR", "Objeto 'Image' no encontrado en JSON")
            write_log("DEBUG", f"Contenido JSON cargado: {json.dumps(data, indent=4)}")
            return

        value = item.get("Value", "Desconocido")

        if value == WAE_VALUE:
            set_status(f"Estado actual: WAE ({value})", "#2ecc71")
        elif value == BAG_VALUE:
            set_status(f"Estado actual: BAG ({value})", "#2ecc71")
        else:
            set_status(f"Estado desconocido: {value}", "#f1c40f")

        # Botón habilitado solo si el valor actual difiere del seleccionado
        selected_value = WAE_VALUE if mode_var.get() == "WAE" else BAG_VALUE
        apply_button.configure(state="normal" if value != selected_value else "disabled")

        write_log("DEBUG", f"Estado detectado: {value}")

    except Exception as e:
        set_status("Error leyendo estado actual", "#e74c3c")
        apply_button.configure(state="disabled")
        write_log("ERROR", "Error al detectar estado", e)

# ==================================================
# ACTIONS
# ==================================================
def apply_changes():
    try:
        data = load_json()
        item = get_image_item(data)
        if item is None:
            raise ValueError("Objeto 'Image' no encontrado")

        old_value = item["Value"]
        new_value = WAE_VALUE if mode_var.get() == "WAE" else BAG_VALUE

        create_backup()
        item["Value"] = new_value
        save_json(data)

        write_log("INFO", f"Cambio aplicado: {old_value} -> {new_value}")
        refresh_state()

        messagebox.showinfo(
            "Cambio aplicado",
            f"El valor fue actualizado correctamente:\n\n{old_value} → {new_value}"
        )

    except Exception as e:
        write_log("ERROR", "Error aplicando cambio", e)
        messagebox.showerror("Error", "No se pudo aplicar el cambio.\nRevisar logs.")

def restore_backup_action():
    if not messagebox.askyesno(
        "Restaurar estado anterior",
        "Esta acción deshará el último cambio.\n¿Deseas continuar?"
    ):
        return
    try:
        restore_last_backup()
        refresh_state()
        messagebox.showinfo("Restaurado", "Último estado restaurado correctamente.")
    except Exception as e:
        write_log("ERROR", "Error restaurando backup", e)
        messagebox.showerror("Error", "No se pudo restaurar el backup.")

# ==================================================
# UI - TEMA OSCURO
# ==================================================
ctk.set_appearance_mode("Dark")
ctk.set_default_color_theme("dark-blue")

app = ctk.CTk()
app.title("Editor de Image – WAE / BAG")
app.geometry("560x400")
app.resizable(False, False)

# -------------------------
# Icono portátil
# -------------------------
icon_path = resource_path(ICON_FILE)
if os.path.exists(icon_path):
    app.iconbitmap(icon_path)
else:
    write_log("WARNING", f"Icono no encontrado: {icon_path}")

# ==================================================
# UI ELEMENTS
# ==================================================
ctk.CTkLabel(
    app,
    text="Gestión de Image Value",
    font=ctk.CTkFont(size=20, weight="bold")
).pack(pady=(20, 10))

status_label = ctk.CTkLabel(app, text="Estado actual: ---", font=ctk.CTkFont(size=14))
status_label.pack(pady=10)

mode_var = ctk.StringVar(value="WAE")
ctk.CTkOptionMenu(
    app,
    values=["WAE", "BAG"],
    variable=mode_var,
    width=280,
    command=lambda _: refresh_state()
).pack(pady=10)

apply_button = ctk.CTkButton(
    app,
    text="Aplicar cambios",
    width=300,
    height=40,
    command=apply_changes
)
apply_button.pack(pady=(20, 10))

ctk.CTkButton(
    app,
    text="Restaurar último estado",
    width=300,
    height=40,
    fg_color="#c0392b",
    hover_color="#922b21",
    command=restore_backup_action
).pack(pady=10)

ctk.CTkLabel(
    app,
    text="Powered by AntonDev",
    font=ctk.CTkFont(size=11)
).pack(side="bottom", pady=15)

# ==================================================
# INICIO
# ==================================================
write_log("INFO", "Aplicación iniciada")
refresh_state()
app.mainloop()
write_log("INFO", "Aplicación cerrada")
