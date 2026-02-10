import os
import re
import json
import asyncio
import hashlib
from typing import List, Dict, Optional, Tuple
from collections import defaultdict
from dotenv import load_dotenv
from pydantic import BaseModel
from cerebras.cloud.sdk import Cerebras
from thefuzz import fuzz

# --- 1. CONFIGURATION & CLIENT ---
load_dotenv()

API_KEY = os.environ.get("CEREBRAS_API_KEY")
CEREBRAS_MODEL = "llama-3.3-70b" 
CHUNK_SIZE_PAGES = 2  # Reduced for better accuracy

if not API_KEY:
    print("WARNING: CEREBRAS_API_KEY not found. Ensure .env is set.")

try:
    client = Cerebras(api_key=API_KEY)
except Exception as e:
    print(f"Client Init Error: {e}")
    client = None

# --- 2. DATA MODELS ---
class AnalysisItem(BaseModel):
    id: int
    section: str
    details: str
    page_numbers: List[int] = []
    verbatim_quote: str = ""
    confidence_score: float = 0.0

class DownloadRequest(BaseModel):
    filename: str
    analysis: List[AnalysisItem]

class RFPRequest(BaseModel):
    rfp_analysis_text: str
    filename: str

# --- 3. CONSTANTS (Full Schema) ---
RFP_EXTRACTION_SCHEMA = {
    "1. Overview / Introduction": ["Background", "Purpose of RFP", "Project Summary"],
    "2. Scope of Work (SOW)": ["Objectives", "In-Scope items", "Out-of-Scope items", "Service/Project Requirements"],
    "3. Eligibility Criteria": ["Mandatory Requirements", "Technical Eligibility", "Financial Eligibility", "Certifications & Experience Requirements"],
    "4. Technical Details / Requirements": ["Functional Requirements", "Technical Specifications", "Solution Architecture Requirements", "Security & Compliance Requirements", "Implementation / Methodology"],
    "5. Commercials / Tender Costs": ["Tender Document Fee", "EMD (Earnest Money Deposit)", "Performance Security / Bank Guarantee", "Pricing Format / BOQ", "Taxes & Payment Terms"],
    "6. Deliverables": ["Reports & Documentation", "Tools / Configurations", "Services to be Provided", "Timelines & Milestones"],
    "7. SLAs (Service Level Agreements)": ["Response Time", "Resolution Time", "Uptime / Availability", "Penalty Clauses"],
    "8. Terms & Conditions": ["Contract Period", "Confidentiality & IP Rights", "Termination Clause", "Legal & Compliance Requirements"],
    "9. Evaluation Criteria": ["Technical Evaluation Method", "Commercial Evaluation Method", "Scoring Pattern"],
    "10. Submission Instructions": ["Submission Format", "Required Forms", "Submission Deadline", "Mode (Online/Offline)"],
    "11. Annexures / Appendices": ["Declarations & Forms", "Compliance Checklists", "BOQ Format", "Templates"],
    "12. Additional Important Information": ["Miscellaneous Clauses", "Special Constraints", "Legal Disclaimers", "Critical Dates"]
}

# --- 4. ENHANCED HELPER FUNCTIONS ---
def normalize_text(text):
    if not text: return ""
    text = re.sub(r'[\n\t\r]', ' ', text)
    return re.sub(r'\s+', ' ', text).strip()

def parse_custom_file_format(full_content: str) -> List[Dict]:
    """Splits the file content by '--- PAGE X ---' headers with accurate page tracking."""
    pages = re.split(r'--- PAGE (\d+) ---', full_content)
    parsed_pages = []
    
    # The regex split gives us: [text, page_num, text, page_num, ...]
    for i in range(1, len(pages), 2):
        if i + 1 < len(pages):
            page_num = int(pages[i])
            page_text = pages[i + 1].strip()
            
            if page_text:
                parsed_pages.append({
                    'page_num': page_num,
                    'text': page_text,
                    'section_cues': detect_section_cues(page_text),
                    'hash': hashlib.md5(page_text.encode()).hexdigest()[:8]
                })
    
    return parsed_pages

def detect_section_cues(text: str) -> List[Tuple[str, int]]:
    """Detect section headers with their relative position in text."""
    section_cues = []
    lines = text.split('\n')
    
    # More precise section patterns
    section_patterns = [
        (r'^\s*(?:1\.?\s+)?(?:OVERVIEW|INTRODUCTION|BACKGROUND)', 'Overview'),
        (r'^\s*(?:2\.?\s+)?(?:SCOPE\s+OF\s+WORK|SOW)', 'Scope'),
        (r'^\s*(?:3\.?\s+)?(?:ELIGIBILITY|QUALIFICATION)', 'Eligibility'),
        (r'^\s*(?:4\.?\s+)?(?:TECHNICAL|REQUIREMENT|SPECIFICATION)', 'Technical'),
        (r'^\s*(?:5\.?\s+)?(?:COMMERCIAL|COST|PRICE|BUDGET|FINANCIAL)', 'Commercial'),
        (r'^\s*(?:6\.?\s+)?(?:DELIVERABLE|DELIVERY)', 'Deliverables'),
        (r'^\s*(?:7\.?\s+)?(?:SLA|SERVICE\s+LEVEL)', 'SLAs'),
        (r'^\s*(?:8\.?\s+)?(?:TERM|CONDITION|LEGAL)', 'Terms'),
        (r'^\s*(?:9\.?\s+)?(?:EVALUATION|SCORING)', 'Evaluation'),
        (r'^\s*(?:10\.?\s+)?(?:SUBMISSION|SUBMIT)', 'Submission'),
        (r'^\s*(?:11\.?\s+)?(?:ANNEX|APPENDIX|ATTACHMENT)', 'Annexures'),
    ]
    
    for line_num, line in enumerate(lines[:30]):  # Check first 30 lines
        line_stripped = line.strip()
        if len(line_stripped) < 100 and (line_stripped.isupper() or ':' in line_stripped or re.match(r'^\d+\.', line_stripped)):
            for pattern, section_name in section_patterns:
                if re.search(pattern, line_stripped, re.IGNORECASE):
                    section_cues.append((section_name, line_num))
                    break
    
    return section_cues

def is_question_format(text: str) -> bool:
    """Check if text is in questionnaire format (should be excluded)."""
    text_lower = text.lower().strip()
    
    # Check if it's a direct question
    if text_lower.endswith('?'):
        return True
    
    # Check for question patterns
    question_patterns = [
        r'^\s*(?:Q|Question)\s*\d*[:\.]',
        r'^\s*(?:Does|Do|Is|Are|Has|Have|Can|Will)\s+[A-Z]',
        r'^\s*Please\s+(?:provide|describe|explain|list|detail|submit|attach)',
        r'^\s*Describe\s+',
        r'^\s*Explain\s+',
        r'^\s*Provide\s+',
        r'^\s*List\s+',
        r'^\s*Indicate\s+',
        r'^\s*Specify\s+',
        r'^\s*Mention\s+',
        r'^\s*Submit\s+',
        r'^\s*Attach\s+',
        r'^\s*Upload\s+',
    ]
    
    for pattern in question_patterns:
        if re.search(pattern, text, re.IGNORECASE):
            return True
    
    # Check for questionnaire indicators
    if any(indicator in text_lower for indicator in [
        '? (yes/no)', '? (yes/no/na)', 'yes/no', 'complied/partial/not complied',
        'complied/not complied', 'answer the following', 'please answer'
    ]):
        return True
    
    return False

def is_checklist_format(text: str) -> bool:
    """Check if text is a checklist item (should be converted to requirement)."""
    text_lower = text.lower().strip()
    
    # Checklist patterns
    checklist_patterns = [
        r'^\s*□\s+',
        r'^\s*☐\s+',
        r'^\s*\[\s*\]\s+',
        r'^\s*[•\-*]\s+',
        r'^\s*\d+\.\s+',
        r'^\s*[a-z]\)\s+',
    ]
    
    for pattern in checklist_patterns:
        if re.search(pattern, text, re.IGNORECASE):
            return True
    
    return False

def convert_checklist_to_requirement(text: str) -> str:
    """Convert checklist items to requirement statements."""
    # Remove checklist markers
    text = re.sub(r'^\s*[□☐\[\]\s•\-*]\s*', '', text)
    text = re.sub(r'^\s*\d+[\.\)]\s*', '', text)
    text = re.sub(r'^\s*[a-z][\.\)]\s*', '', text)
    
    # Convert to requirement statement
    text = text.strip()
    if text and not text.endswith('.'):
        text += '.'
    
    return text

def extract_actual_requirements(text: str) -> str:
    """Extract actual requirements, filtering out questions and converting checklists."""
    lines = text.split('\n')
    requirements = []
    
    for line in lines:
        line = line.strip()
        if not line or len(line) < 5:
            continue
        
        # Skip if it's clearly a question
        if is_question_format(line):
            continue
        
        # Skip if it's a form field indicator
        if re.search(r'[_]{5,}|\.{5,}|___________', line):
            continue
        
        # If it's a checklist item, convert to requirement
        if is_checklist_format(line):
            requirement = convert_checklist_to_requirement(line)
            if requirement and len(requirement) > 10:
                requirements.append(requirement)
        else:
            # Keep if it's a requirement statement
            if len(line) > 10 and not line.startswith('(') and not line.endswith('?'):
                requirements.append(line)
    
    return '\n'.join(requirements)

def create_intelligent_chunks(pages: List[Dict], chunk_size: int = 2) -> List[Dict]:
    """Create chunks that respect section boundaries with better logic."""
    chunks = []
    current_chunk = []
    current_pages = []
    
    for page in pages:
        current_chunk.append(page['text'])
        current_pages.append(page['page_num'])
        
        # Check if we should break chunk
        should_break = False
        
        # Check if this page starts a new major section
        section_cues = page.get('section_cues', [])
        if section_cues and len(current_chunk) >= 1:
            # Check if this is a major section start
            major_sections = ['Scope', 'Technical', 'Commercial', 'Eligibility']
            for cue_name, _ in section_cues:
                if cue_name in major_sections:
                    should_break = True
                    break
        
        # Break if chunk is getting too large
        if len(' '.join(current_chunk)) > 3000:
            should_break = True
        
        # Break at natural boundaries (after chunk_size pages)
        if len(current_chunk) >= chunk_size:
            should_break = True
        
        if should_break and current_chunk:
            combined_text = '\n\n'.join(current_chunk)
            chunks.append({
                'text': combined_text,
                'pages': current_pages.copy(),
                'section_cues': detect_section_cues(combined_text),
                'start_page': current_pages[0],
                'end_page': current_pages[-1]
            })
            current_chunk = []
            current_pages = []
    
    # Add remaining content
    if current_chunk:
        combined_text = '\n\n'.join(current_chunk)
        chunks.append({
            'text': combined_text,
            'pages': current_pages,
            'section_cues': detect_section_cues(combined_text),
            'start_page': current_pages[0],
            'end_page': current_pages[-1]
        })
    
    return chunks

# --- 5. IMPROVED EXTRACTION LOGIC WITH BETTER JSON HANDLING ---
def safe_json_parse(json_string: str) -> List[Dict]:
    """Safely parse JSON with error recovery."""
    try:
        # First try normal parsing
        data = json.loads(json_string)
        
        # Handle different response formats
        if isinstance(data, dict):
            if "analysis" in data:
                return data["analysis"]
            elif "extractions" in data:
                return data["extractions"]
            elif "items" in data:
                return data["items"]
            # Convert dict to list if it's a single item
            elif all(key in data for key in ["section", "details"]):
                return [data]
            else:
                # Try to extract all dict values that look like extraction items
                items = []
                for value in data.values():
                    if isinstance(value, dict) and "section" in value:
                        items.append(value)
                    elif isinstance(value, list):
                        items.extend([item for item in value if isinstance(item, dict) and "section" in item])
                return items if items else []
        elif isinstance(data, list):
            return data
        else:
            return []
            
    except json.JSONDecodeError as e:
        print(f"  ⚠️ JSON parse error: {str(e)[:100]}")
        # Try to fix common JSON issues
        try:
            # Fix unescaped quotes
            json_string = re.sub(r'(?<!\\)"', r'\"', json_string)
            json_string = re.sub(r'\\"', '"', json_string)
            
            # Fix missing commas
            json_string = re.sub(r'}\s*{', '},{', json_string)
            
            # Try parsing again
            data = json.loads(f'[{json_string}]' if not json_string.startswith('[') else json_string)
            return data if isinstance(data, list) else []
        except:
            return []
    except Exception as e:
        print(f"  ⚠️ Other JSON error: {e}")
        return []

def extract_from_chunk(chunk_text: str, chunk_id: int, page_numbers: List[int]) -> List[Dict]:
    if not client: return []

    system_prompt = """You are a PRECISION RFP ANALYST. Extract ONLY factual requirements and specifications.

CRITICAL RULES:
1. Extract ONLY statements of fact, requirements, obligations, or specifications.
2. DO NOT extract questions, prompts, or instructional text.
3. Convert checklist items (□, •, numbers) into requirement statements.
4. Preserve EXACT numbers, dates, currencies (₹, $, £).
5. Include page references when possible.

FILTER OUT:
- Questions starting with "Does", "Is", "Are", "Has", "Have", "Can", "Will", "Please"
- Questionnaire items ending with "?"
- Instructional phrases like "Please provide details"
- Form fields like "___________"

CONVERT CHECKLISTS TO REQUIREMENTS:
□ Antivirus installed → "Antivirus must be installed"
• Regular patching required → "Regular patching is required"
1. MFA implementation → "MFA must be implemented"

OUTPUT FORMAT (JSON array):
[
  {
    "section": "Main section name matching RFP_EXTRACTION_SCHEMA",
    "sub_section": "Subsection name",
    "details": "Extracted requirement statement",
    "confidence": 85,
    "verbatim_quote": "Exact important quote",
    "is_requirement": true,
    "page_reference": PageNumber
  }
]
"""

    # Get section cues from this chunk
    section_cues = detect_section_cues(chunk_text[:1000])

    user_prompt = f"""EXTRACTION TARGET: Extract ACTUAL REQUIREMENTS from RFP text.

CHUNK ID: {chunk_id} (Pages: {page_numbers})
SECTION CUES: {', '.join([f'{c[0]}' for c in section_cues]) if section_cues else 'None'}

REQUIRED SECTIONS (map to these exactly):
{json.dumps(RFP_EXTRACTION_SCHEMA, indent=2)}

TEXT TO ANALYZE:
{chunk_text[:3500]}

CRITICAL INSTRUCTIONS:
1. Extract ONLY requirements, specifications, obligations.
2. CONVERT checklist items to requirement statements.
3. IGNORE questions and instructional text.
4. Preserve exact currency symbols (₹, $, £).
5. Include SINGLE page reference from: {page_numbers} (use first page number).
6. Mark confidence 90+ for clear requirements, 70-89 for inferred.

EXAMPLES:
- "□ Antivirus must be installed on all endpoints" → "Antivirus must be installed on all endpoints" (confidence: 95)
- "Does the bidder have experience?" → SKIP (question)
- "Please provide details" → SKIP (instruction)
- "EMD: ₹7,00,000" → "EMD of ₹7,00,000 is required" (confidence: 98)

Output valid JSON array only."""

    try:
        chat_completion = client.chat.completions.create(
            messages=[
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt}
            ],
            model=CEREBRAS_MODEL,
            temperature=0.1,
            max_tokens=4000,
            response_format={"type": "json_object"}, 
        )
        
        response_text = chat_completion.choices[0].message.content
        extracted_items = safe_json_parse(response_text)
        
        # Add SINGLE page reference to each item (not list)
        for item in extracted_items:
            if "page_reference" not in item:
                # Use first page number from chunk
                item["page_reference"] = page_numbers[0] if page_numbers else 1
            # Ensure page_reference is a single integer, not a list
            if isinstance(item.get("page_reference"), list):
                item["page_reference"] = item["page_reference"][0] if item["page_reference"] else 1
        
        return extracted_items
        
    except Exception as e:
        print(f"  ⚠️ Chunk {chunk_id} Error: {e}")
        return []

def find_best_section_match(target: str, found_sections: List[str]) -> Optional[str]:
    """Find the best matching section with improved accuracy."""
    target_lower = target.lower().replace('(', '').replace(')', '').strip()
    
    # Direct match
    for section in found_sections:
        section_lower = section.lower()
        if (target_lower in section_lower or section_lower in target_lower or
            fuzz.ratio(target_lower, section_lower) > 85):
            return section
    
    # Enhanced keyword matching
    keyword_map = {
        'overview': ['introduction', 'background', 'preamble', 'project summary'],
        'scope': ['sow', 'work', 'objectives', 'in-scope', 'out-of-scope', 'service'],
        'technical': ['requirement', 'specification', 'architecture', 'functional', 'technical details'],
        'commercial': ['cost', 'price', 'budget', 'payment', 'tender', 'emd', 'commercials', 'fee'],
        'eligibility': ['qualification', 'requirement', 'mandatory', 'experience', 'certification'],
        'deliverable': ['output', 'document', 'report', 'delivery', 'milestone', 'tools'],
        'sla': ['service level', 'performance', 'guarantee', 'response time', 'resolution time'],
        'term': ['condition', 'legal', 'contract', 'period', 'confidentiality'],
        'evaluation': ['scoring', 'score', 'assessment', 'evaluation criteria', 'method'],
        'submission': ['submit', 'proposal', 'bid', 'deadline', 'format'],
        'annexure': ['appendix', 'attachment', 'schedule', 'form', 'template']
    }
    
    for key, aliases in keyword_map.items():
        if key in target_lower:
            for section in found_sections:
                section_lower = section.lower()
                for alias in aliases:
                    if alias in section_lower:
                        return section
    
    return None

def merge_subsection_content(subsection_map: Dict, target_subsection: str, page_numbers: set) -> Tuple[str, set]:
    """Merge all content for a specific subsection with page tracking."""
    best_match = None
    best_score = 0
    
    target_lower = target_subsection.lower()
    
    for found_sub, items in subsection_map.items():
        found_lower = found_sub.lower()
        score = fuzz.token_sort_ratio(target_lower, found_lower)
        
        # Also check for partial matches
        if target_lower in found_lower or found_lower in target_lower:
            score = max(score, 90)
        
        if score > best_score and score > 70:
            best_score = score
            best_match = found_sub
    
    if best_match:
        all_content = []
        for item in subsection_map[best_match]:
            content = item['content']
            page_ref = item.get('page_reference', 1)
            
            # Handle page_reference whether it's a list or single value
            if isinstance(page_ref, list):
                # Take the first page number from the list
                page_ref = page_ref[0] if page_ref else 1
            
            # Convert to integer
            try:
                page_ref_int = int(page_ref)
            except (ValueError, TypeError):
                page_ref_int = 1
            
            # Skip if it's a question
            if is_question_format(content):
                continue
                
            # Extract and clean actual requirements
            clean_content = extract_actual_requirements(content)
            if clean_content and len(clean_content.strip()) > 10:
                all_content.append(clean_content)
                page_numbers.add(page_ref_int)
        
        # Deduplicate similar content
        unique_content = []
        for content in all_content:
            is_duplicate = False
            for unique in unique_content:
                if fuzz.token_set_ratio(content, unique) > 85:
                    is_duplicate = True
                    break
            if not is_duplicate:
                unique_content.append(content)
        
        return "\n\n".join(unique_content), page_numbers
    
    return "", page_numbers

# --- 6. ENHANCED MERGE LOGIC WITH VALIDATION ---
def merge_results(all_extracted_items: List[Dict]) -> List[AnalysisItem]:
    """Smart merging with content validation and accuracy checking."""
    
    # Group by section and subsection with page tracking
    section_map = defaultdict(lambda: defaultdict(list))
    
    for item in all_extracted_items:
        section = item.get('section', '').strip()
        subsection = item.get('sub_section', 'General').strip()
        content = item.get('details', '').strip()
        confidence = item.get('confidence', 0)
        verbatim = item.get('verbatim_quote', '').strip()
        is_requirement = item.get('is_requirement', True)
        page_ref = item.get('page_reference', 1)
        
        if not content or len(content) < 10:
            continue
            
        # Filter out low confidence, questions, and non-requirements
        if (confidence < 50 or 
            content.lower() in ['not found', 'not specified', 'n/a', 'none', ''] or
            is_question_format(content) or
            not is_requirement):
            continue
        
        # Clean and validate content
        clean_content = extract_actual_requirements(content)
        if not clean_content:
            continue
        
        section_map[section][subsection].append({
            'content': clean_content,
            'confidence': confidence,
            'verbatim': verbatim,
            'page_reference': page_ref
        })
    
    # Merge and deduplicate
    final_sections = []
    unique_id = 1
    
    for main_section, subsections in RFP_EXTRACTION_SCHEMA.items():
        merged_content = ""
        all_quotes = []
        page_numbers_set = set()
        total_confidence = 0
        item_count = 0
        
        # Try to match extracted sections to our schema
        found_section_keys = list(section_map.keys())
        best_match = find_best_section_match(main_section, found_section_keys)
        
        if best_match:
            for subsection in subsections:
                # Find matching subsection content
                sub_content, page_numbers_set = merge_subsection_content(
                    section_map[best_match], 
                    subsection, 
                    page_numbers_set
                )
                
                if sub_content and sub_content.strip() and len(sub_content.strip()) > 20:
                    # Add subsection header with bold formatting
                    merged_content += f"**{subsection}**\n{sub_content}\n\n"
                    
                    # Collect quotes and calculate average confidence
                    for item_list in section_map[best_match].values():
                        for item in item_list:
                            if item['verbatim']:
                                all_quotes.append(item['verbatim'])
                            total_confidence += item['confidence']
                            item_count += 1
        
        # Calculate average confidence for this section
        avg_confidence = (total_confidence / item_count) if item_count > 0 else 0.0
        
        # If nothing found, provide appropriate message
        if not merged_content.strip():
            # Check if this section is critical
            critical_sections = ["2. Scope of Work (SOW)", "4. Technical Details / Requirements", 
                               "5. Commercials / Tender Costs", "3. Eligibility Criteria"]
            if main_section in critical_sections:
                merged_content = "**Note: Requirements for this section were not explicitly stated or were embedded in other sections.**"
            else:
                merged_content = "No specific requirements provided in RFP for this section."
            avg_confidence = 0.0
        else:
            # Convert page numbers set to sorted list
            page_numbers_set = sorted(page_numbers_set)
        
        final_sections.append(AnalysisItem(
            id=unique_id,
            section=main_section,
            details=merged_content.strip(),
            page_numbers=list(page_numbers_set) if page_numbers_set else [1],
            verbatim_quote=' | '.join(set(all_quotes))[:500] if all_quotes else "",
            confidence_score=round(avg_confidence / 100, 2)  # Convert to 0-1 scale
        ))
        unique_id += 1
    
    return final_sections

# --- 7. VALIDATION AND QUALITY CHECK ---
def validate_extraction_quality(analysis_items: List[AnalysisItem]) -> Dict:
    """Validate the quality of the extraction."""
    
    validation = {
        "total_sections": len(analysis_items),
        "sections_with_content": 0,
        "average_confidence": 0.0,
        "critical_sections_missing": [],
        "estimated_accuracy": 0.0,
        "issues_found": [],
        "page_coverage": set(),
        "content_length": 0
    }
    
    critical_sections = ["2. Scope of Work (SOW)", "4. Technical Details / Requirements", 
                        "5. Commercials / Tender Costs", "3. Eligibility Criteria"]
    
    total_confidence = 0
    sections_with_content = 0
    total_content_length = 0
    
    for item in analysis_items:
        # Check if section has meaningful content
        details = item.details.lower()
        content_length = len(item.details)
        total_content_length += content_length
        
        if (content_length > 100 and 
            "no specific" not in details and 
            "not specified" not in details and
            "requirements for this section were not" not in details):
            sections_with_content += 1
        
        total_confidence += item.confidence_score
        
        # Add page numbers to coverage
        validation["page_coverage"].update(item.page_numbers)
        
        # Check for critical sections with no content
        if item.section in critical_sections and content_length < 150:
            validation["critical_sections_missing"].append(item.section)
        
        # Check for common issues
        if "?" in item.details and "does" in details[:50].lower():
            validation["issues_found"].append(f"Possible question in {item.section}")
    
    validation["sections_with_content"] = sections_with_content
    validation["content_length"] = total_content_length
    validation["average_confidence"] = round(total_confidence / len(analysis_items), 2) if analysis_items else 0.0
    
    # Calculate estimated accuracy
    content_ratio = sections_with_content / len(analysis_items) if analysis_items else 0
    confidence_factor = validation["average_confidence"]
    content_density = min(1.0, total_content_length / 5000)  # Normalize content length
    missing_penalty = len(validation["critical_sections_missing"]) * 0.15
    
    validation["estimated_accuracy"] = round(
        min(0.95, (content_ratio * 0.4 + confidence_factor * 0.3 + content_density * 0.3 - missing_penalty)), 
        2
    )
    
    # Convert page_coverage to sorted list
    validation["page_coverage"] = sorted(validation["page_coverage"])
    
    return validation

# --- 8. MAIN PROCESS WITH VALIDATION ---
async def process_rfp_content(file_content_str: str) -> List[AnalysisItem]:
    """Main processing pipeline with validation."""
    pages = parse_custom_file_format(file_content_str)
    
    print(f"📄 Processing {len(pages)} pages...")
    
    # Create intelligent chunks
    chunks = create_intelligent_chunks(pages, CHUNK_SIZE_PAGES)
    all_raw_findings = []
    
    print(f"📊 Created {len(chunks)} intelligent chunks...")
    
    # Process chunks with better error handling
    for i, chunk in enumerate(chunks):
        print(f"  Processing chunk {i+1}/{len(chunks)} (pages {chunk['start_page']}-{chunk['end_page']})")
        
        try:
            chunk_result = await asyncio.to_thread(
                extract_from_chunk, 
                chunk['text'], 
                i+1, 
                chunk['pages']
            )
            
            if chunk_result:
                all_raw_findings.extend(chunk_result)
                print(f"    ✓ Found {len(chunk_result)} items")
            else:
                print(f"    ⚠️ No items found in chunk")
                
        except Exception as e:
            print(f"    ⚠️ Error in chunk {i+1}: {str(e)[:100]}")
        
        # Rate limiting
        await asyncio.sleep(0.5)
    
    print(f"✅ Extracted {len(all_raw_findings)} raw findings, now merging...")
    
    # Merge results
    merged_results = merge_results(all_raw_findings)
    
    # Validate quality
    validation = validate_extraction_quality(merged_results)
    
    print(f"📈 Extraction Quality Report:")
    print(f"   - Sections with content: {validation['sections_with_content']}/{validation['total_sections']}")
    print(f"   - Average confidence: {validation['average_confidence']:.2f}")
    print(f"   - Total content length: {validation['content_length']} chars")
    print(f"   - Pages covered: {len(validation['page_coverage'])} pages")
    print(f"   - Estimated accuracy: {validation['estimated_accuracy']:.0%}")
    
    if validation['critical_sections_missing']:
        print(f"   ⚠️  Missing content in critical sections: {', '.join(validation['critical_sections_missing'])}")
    
    if validation['issues_found']:
        issues = validation['issues_found'][:3]
        print(f"   ⚠️  Issues found: {', '.join(issues)}")
    
    return merged_results