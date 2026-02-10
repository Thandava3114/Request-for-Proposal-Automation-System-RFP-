from fastapi import APIRouter
from app.system_metrics import get_system_metrics

router = APIRouter(prefix="/api/system", tags=["System"])

@router.get("/health")
async def system_health():
    return get_system_metrics()
