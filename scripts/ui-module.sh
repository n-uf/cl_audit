# Sourced (bash) by scripts/ui-guard.sh and Checks/uiguard.sh: where cl_audit's own UI module lives and what it is called.
# The module's name is this one variable, and its folder is Modules/<name>/. Internal modules are plain names (audit_ui),
# only a library takes the cl_* form (cl_ui). A rename is this line, the folder's `git mv`, the name in module_order and
# module_rules (scripts/modules.sh) and the `import` lines in Sources/ and Checks/, nothing else.
ui_module_name="audit_ui"
ui_module_dir="Modules/$ui_module_name"
