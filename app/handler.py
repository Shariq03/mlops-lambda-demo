from mangum import Mangum

from app.main import app

# Lambda entry point: translates Function URL events into ASGI requests.
handler = Mangum(app, lifespan="off")
