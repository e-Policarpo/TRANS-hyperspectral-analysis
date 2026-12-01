"""
T.R.A.N.S. version information.

``__version__`` is the version of this code. Publishing an update means
raising it and running ``packaging/make_release.py``.

``RUNTIME`` names the frozen runtime this code needs: the Python interpreter,
the third-party packages and the bootstrap (``run.py``) baked into the .app.
A code-only update can be installed on top of any app whose runtime number
matches. Raise it whenever a change needs a new app build — a new or upgraded
dependency, a PyInstaller spec change, a ``run.py`` change. The release script
refuses to publish if those files changed but ``RUNTIME`` did not.

Keep this file plain assignments: ``run.py`` reads it as text before any of
``src`` is imported.
"""

__version__ = "2.1.0"
RUNTIME = 1
