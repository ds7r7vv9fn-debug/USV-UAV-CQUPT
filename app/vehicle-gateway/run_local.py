"""Run the adapter with its isolated, J-drive-only dependencies."""
from pathlib import Path
import runpy
import sys

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root / '.deps'))
runpy.run_path(str(root / 'gateway.py'), run_name='__main__')
