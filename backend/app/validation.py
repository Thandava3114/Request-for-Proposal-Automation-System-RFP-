import re
from typing import List, Dict

class RFPValidator:
    def __init__(self):
        self.critical_sections = [
            "Scope of Work (SOW)",
            "Technical Details / Requirements", 
            "Commercials / Tender Costs",
            "Eligibility Criteria"
        ]
    
    def validate_extraction(self, analysis: List[Dict]) -> Dict:
        """Validate the quality of RFP extraction"""
        
        validation = {
            "missing_critical": [],
            "low_confidence": [],
            "possible_issues": [],
            "completeness_score": 0,
            "total_sections_found": 0
        }
        
        # Check for critical sections
        found_sections = [item['section'] for item in analysis]
        for critical in self.critical_sections:
            if critical not in found_sections:
                validation["missing_critical"].append(critical)
        
        # Check content quality
        meaningful_sections = 0
        for item in analysis:
            details = item.get('details', '')
            section_name = item.get('section', '')
            
            # Check if content is meaningful
            if details.lower() in ['not found', 'not specified', '']:
                validation["possible_issues"].append(f"{section_name}: No content")
            elif len(details.split()) > 20:
                meaningful_sections += 1
            
            # Check for specific markers of poor extraction
            if len(details.split()) < 10 and "not found" not in details.lower():
                validation["low_confidence"].append(section_name)
        
        # Calculate completeness score
        total_sections = 12  # Our schema has 12 sections
        validation["total_sections_found"] = meaningful_sections
        validation["completeness_score"] = round((meaningful_sections / total_sections) * 100, 1)
        
        return validation
    
    def get_extraction_quality(self, analysis: List[Dict]) -> str:
        """Get a simple quality rating"""
        validation = self.validate_extraction(analysis)
        score = validation["completeness_score"]
        
        if score >= 80:
            return "Excellent"
        elif score >= 60:
            return "Good"
        elif score >= 40:
            return "Fair"
        else:
            return "Poor"