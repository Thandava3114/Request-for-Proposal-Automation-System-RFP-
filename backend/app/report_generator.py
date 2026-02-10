import os
import re
import uuid
import requests
import io
import base64
import json
import shutil
from datetime import datetime
from typing import List, Dict
from dotenv import load_dotenv

# PDF & Document Processing
from fpdf import FPDF
from reportlab.lib.pagesizes import letter
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Image as ReportLabImage, PageBreak
from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
from reportlab.lib.units import inch
from reportlab.lib import colors
from PIL import Image, ImageDraw, ImageFont

# AI Clients
from groq import Groq
# IMPORT CEREBRAS CLIENT FROM ANALYSIS
from .analysis import client as cerebras_client, CEREBRAS_MODEL

load_dotenv()

# ==========================================
# 1. CONFIGURATION & POLICIES - UPDATED
# ==========================================

GROQ_API_KEY = os.environ.get("GROQ_API_KEY")

# Cloudflare Configuration
CLOUDFLARE_ACCOUNT_ID = os.environ.get("CLOUDFLARE_ACCOUNT_ID")
CLOUDFLARE_API_TOKEN = os.environ.get("CLOUDFLARE_API_TOKEN")
CLOUDFLARE_MODEL_ID = "@cf/stabilityai/stable-diffusion-xl-base-1.0"

GROQ_MODEL_FOR_PROMPTS = "llama-3.3-70b-versatile"

MAX_IMAGES_PER_DOC = 8
ALLOWED_IMAGE_KEYWORDS = [
    'architecture', 'diagram', 'network', 'topology', 'workflow', 
    'process flow', 'dashboard', 'chart', 'visualization', 'soc',
    'siem', 'timeline', 'framework', 'model', 'structure'
]

PROPOSAL_SECTION_TITLES = [
    "Executive Summary",
    "Organization Profile & Credentials",
    "Understanding of Customer Environment & Risk",
    "Cyber Security Strategy & Approach",
    "Scope of Services",
    "SOC Operating Model (24x7)",
    "SIEM & Log Management Approach",
    "Threat Detection & Use Case Coverage",
    "SOAR & Response Automation",
    "Network & Infrastructure Security Monitoring",
    "Incident Response & Case Management",
    "Threat Intelligence & Proactive Defense",
    "Reporting, SLAs & Governance",
    "Onboarding, Transition & Data Protection",
    "Commercials, Assumptions & Conclusion"
]

# Initialize Groq ONLY for Image Prompting
groq_client = None
if GROQ_API_KEY:
    try:
        groq_client = Groq(api_key=GROQ_API_KEY)
    except Exception as e:
        print(f"Groq Init Error: {e}")

# Create images directory with absolute path
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
IMAGES_DIR = os.path.join(BASE_DIR, "generated_images")
if not os.path.exists(IMAGES_DIR):
    os.makedirs(IMAGES_DIR, exist_ok=True)

# ==========================================
# 2. UPDATED SYSTEM PROMPTS FOR IMAGE PLACEHOLDERS
# ==========================================

PROPOSAL_SYSTEM_PROMPT = """You are a Senior Cyber Security Proposal Architect writing for UNN (Unified National Networks).

CRITICAL CONSTRAINTS:
1. You MUST base ALL content on the provided RFP requirements
2. DO NOT invent capabilities, technologies, or services not mentioned in RFP
3. If RFP is vague, propose reasonable solutions but flag assumptions
4. Maintain professional, authoritative tone
5. Use specific numbers and commitments where RFP provides them

CONTENT RULES:
- Each section: 400-700 words
- Use markdown formatting: ## for subsections, **bold** for emphasis
- Include tables for comparisons or feature matrices
- Include [IMAGE: description] placeholders where visual aids would help
- Number key points for clarity
- Quote RFP requirements verbatim when making commitments

IMAGE PLACEHOLDER GUIDELINES:
- Add [IMAGE: Network Architecture Diagram] for complex network descriptions
- Add [IMAGE: SOC Workflow Diagram] when explaining SOC processes
- Add [IMAGE: Incident Response Timeline] for timelines
- Add [IMAGE: Security Framework] for security frameworks
- Add [IMAGE: Dashboard Screenshot] for monitoring/visualization discussions
- ONLY add image placeholders where visual representation adds value
- Keep descriptions clear and specific"""

# ==========================================
# 3. HELPER FUNCTIONS
# ==========================================

def sanitize_text(text: str) -> str:
    """Sanitize text for PDF encoding."""
    if not text:
        return ""
    
    # Replace Unicode characters
    replacements = {
        '\u2019': "'",  # Right single quotation mark
        '\u2018': "'",  # Left single quotation mark  
        '\u201c': '"',  # Left double quotation mark
        '\u201d': '"',  # Right double quotation mark
        '\u2013': '-',  # En dash
        '\u2014': '-',  # Em dash
        '\u2026': '...',  # Ellipsis
        '\u00A0': ' ',   # Non-breaking space
        '\u2011': '-',   # Non-breaking hyphen
    }
    
    for old, new in replacements.items():
        text = text.replace(old, new)
    
    # Remove any other non-ASCII characters
    text = text.encode('ascii', 'ignore').decode('ascii')
    
    return text

def filter_questions_from_content(content: str) -> str:
    """Remove questionnaire items from content."""
    if not content:
        return ""
    
    lines = content.split('\n')
    filtered_lines = []
    
    for line in lines:
        line = line.strip()
        if not line:
            continue
            
        # Skip if it's a question
        if re.match(r'^(?:Does|Do|Is|Are|Has|Have|Can|Will|Please|Describe|Explain|Provide|List)\s+', line, re.IGNORECASE):
            continue
            
        # Skip if it ends with ? and is short
        if line.endswith('?') and len(line) < 100:
            continue
            
        # Skip checkbox indicators
        if re.search(r'□|☐|[_]{5,}|\.{5,}', line):
            continue
            
        filtered_lines.append(line)
    
    return '\n'.join(filtered_lines)

def extract_relevant_part(content: str, keyword: str) -> str:
    """Extract the part of content relevant to a keyword"""
    lines = content.split('\n')
    relevant = []
    in_relevant_section = False
    
    for line in lines:
        line_lower = line.lower()
        keyword_lower = keyword.lower()
        
        if keyword_lower in line_lower:
            in_relevant_section = True
            relevant.append(line)
        elif in_relevant_section and line.strip() and not line.startswith('**'):
            relevant.append(line)
        elif in_relevant_section and not line.strip():
            # If we hit an empty line after relevant section, break
            if len(relevant) > 0:
                break
    
    return '\n'.join(relevant) if relevant else ""

def map_rfp_to_proposal_sections(rfp_analysis: List[Dict]) -> Dict[str, str]:
    """Map extracted RFP sections to proposal sections"""
    
    # Convert AnalysisItem to dict if needed
    if hasattr(rfp_analysis[0], 'dict'):
        extracted_data = {item.section: item.details for item in rfp_analysis}
    else:
        extracted_data = {item['section']: item['details'] for item in rfp_analysis}
    
    # Define how RFP sections map to proposal sections
    mapping = {
        "Executive Summary": ["1. Overview / Introduction", "Background", "Purpose of RFP", "Project Summary"],
        "Organization Profile & Credentials": ["3. Eligibility Criteria", "Mandatory Requirements", "Technical Eligibility", "Certifications & Experience Requirements"],
        "Understanding of Customer Environment & Risk": ["1. Overview / Introduction", "Background", "Project Summary"],
        "Cyber Security Strategy & Approach": ["4. Technical Details / Requirements", "Solution Architecture Requirements", "Implementation / Methodology", "Security & Compliance Requirements"],
        "Scope of Services": ["2. Scope of Work (SOW)", "Objectives", "In-Scope items", "Out-of-Scope items", "Service/Project Requirements"],
        "SOC Operating Model (24x7)": ["7. SLAs (Service Level Agreements)", "Response Time", "Resolution Time", "Uptime / Availability", "Penalty Clauses"],
        "SIEM & Log Management Approach": ["4. Technical Details / Requirements", "Functional Requirements", "Technical Specifications", "Tools / Configurations"],
        "Threat Detection & Use Case Coverage": ["4. Technical Details / Requirements", "Security & Compliance Requirements", "Functional Requirements"],
        "SOAR & Response Automation": ["4. Technical Details / Requirements", "Implementation / Methodology", "Tools / Configurations"],
        "Network & Infrastructure Security Monitoring": ["4. Technical Details / Requirements", "Technical Specifications", "Security & Compliance Requirements"],
        "Incident Response & Case Management": ["7. SLAs (Service Level Agreements)", "Resolution Time", "Penalty Clauses", "Services to be Provided"],
        "Threat Intelligence & Proactive Defense": ["4. Technical Details / Requirements", "Security & Compliance Requirements", "Implementation / Methodology"],
        "Reporting, SLAs & Governance": ["6. Deliverables", "7. SLAs (Service Level Agreements)", "Reports & Documentation", "Response Time", "Resolution Time", "Uptime / Availability"],
        "Onboarding, Transition & Data Protection": ["8. Terms & Conditions", "Implementation / Methodology", "Confidentiality & IP Rights", "Legal & Compliance Requirements"],
        "Commercials, Assumptions & Conclusion": ["5. Commercials / Tender Costs", "9. Evaluation Criteria", "10. Submission Instructions", "Tender Document Fee", "EMD (Earnest Money Deposit)", "Performance Security / Bank Guarantee", "Pricing Format / BOQ", "Taxes & Payment Terms", "Technical Evaluation Method", "Commercial Evaluation Method", "Scoring Pattern", "Submission Format", "Required Forms", "Submission Deadline", "Mode (Online/Offline)"]
    }
    
    # Build context for each proposal section
    section_contexts = {}
    
    for proposal_section, rfp_keys in mapping.items():
        context_parts = []
        
        for key in rfp_keys:
            # Check if key is a main section
            if key in extracted_data:
                content = extracted_data[key]
                if content and content.lower() not in ['not found', 'not specified', 'information not clearly specified in rfp']:
                    context_parts.append(f"=== {key} ===\n{content}")
            else:
                # Check subsections in all sections
                for rfp_section, content in extracted_data.items():
                    if content and key.lower() in content.lower():
                        relevant_part = extract_relevant_part(content, key)
                        if relevant_part:
                            context_parts.append(f"=== {rfp_section} ===\nRelevant to {key}:\n{relevant_part}")
        
        if context_parts:
            section_contexts[proposal_section] = "\n\n".join(context_parts)
        else:
            section_contexts[proposal_section] = "No specific RFP requirements found for this section."
    
    return section_contexts

# ==========================================
# 4. CONTENT GENERATION WITH ERROR HANDLING
# ==========================================

def generate_section_content(section_title: str, rfp_analysis: List[Dict]) -> str:
    """Generate proposal content with image placeholders"""
    
    # Map RFP data to this proposal section
    mapped_context = map_rfp_to_proposal_sections(rfp_analysis)
    section_context = mapped_context.get(section_title, "")
    
    if not section_context or "No specific RFP requirements" in section_context:
        return f"**Note:** Standard best practices applied as specific RFP requirements were not provided for {section_title}.\n\n"
    
    # FILTER OUT QUESTIONS from the context
    section_context = filter_questions_from_content(section_context)
    
    # Create targeted prompt with image guidance
    user_prompt = f"""PROPOSAL SECTION TO WRITE: {section_title}

RFP REQUIREMENTS FOR THIS SECTION (extracted from customer RFP):
{section_context[:8000]}

INSTRUCTIONS:
1. Write a professional proposal section addressing ONLY the requirements above
2. Structure with clear subsections using ## headers
3. Include specific commitments for each RFP requirement
4. Use bullet points or numbered lists where appropriate
5. INCLUDE [IMAGE: description] PLACEHOLDERS where visual representation would help
6. Image guidelines:
   - Use [IMAGE: Network Architecture Diagram] for network designs
   - Use [IMAGE: SOC Workflow Diagram] for SOC processes
   - Use [IMAGE: Incident Response Timeline] for timelines
   - Use [IMAGE: Security Framework] for security models
   - Use [IMAGE: Dashboard View] for monitoring interfaces
   - Only add 1-2 images per section max
7. Do not invent requirements not in the RFP
8. Keep it concise (400-600 words)
9. Reference RFP requirements explicitly

FORMAT:
Start directly with content (no section title). Use ## for subsections, **bold** for emphasis.
Include image placeholders where appropriate."""
    
    try:
        print(f"   > [CEREBRAS] Generating '{section_title}' with image placeholders...")
        
        # Check if client exists
        if not cerebras_client:
            print(f"   ❌ Cerebras client not initialized")
            return f"**Error: AI client not available for section '{section_title}'**\n\n"
        
        # Make API call with timeout
        completion = cerebras_client.chat.completions.create(
            model=CEREBRAS_MODEL,
            messages=[
                {"role": "system", "content": PROPOSAL_SYSTEM_PROMPT},
                {"role": "user", "content": user_prompt}
            ],
            temperature=0.3,
            max_tokens=2000,
            timeout=30  # 30 second timeout
        )
        
        if not completion or not completion.choices:
            print(f"   ❌ Empty response from Cerebras for '{section_title}'")
            return f"**Error: Empty response from AI for section '{section_title}'**\n\n"
        
        content = completion.choices[0].message.content
        
        # Check if content is valid
        if not content or len(content.strip()) < 50:
            print(f"   ⚠️ Very short response for '{section_title}'")
            return f"**Insufficient content generated for section '{section_title}'. Please review manually.**\n\n"
        
        # Ensure the content doesn't start with the section title
        if section_title.lower() in content[:100].lower():
            lines = content.split('\n')
            if lines[0].strip().lower() == section_title.lower():
                content = '\n'.join(lines[1:])
        
        # Sanitize content for PDF
        content = sanitize_text(content)
        
        print(f"   ✓ Generated {len(content)} characters for '{section_title}'")
        return content
        
    except Exception as e:
        print(f"   ❌ Cerebras API Error ({section_title}): {e}")
        return f"**Error generating content: {str(e)[:100]}**\n\n"

# ==========================================
# 5. IMAGE HANDLING FUNCTIONS (FIXED)
# ==========================================

def detect_image_placeholders(content: str) -> List[Dict]:
    """Detect all image placeholders in content and extract descriptions."""
    if not content:
        return []
    
    image_patterns = [
        r'\[IMAGE:\s*(.*?)\]',
        r'\[IMAGE PLACEHOLDER:\s*(.*?)\]',
        r'\[DIAGRAM:\s*(.*?)\]',
        r'\[CHART:\s*(.*?)\]',
        r'\[VISUAL:\s*(.*?)\]'
    ]
    
    images = []
    for pattern in image_patterns:
        matches = re.finditer(pattern, content, re.IGNORECASE)
        for match in matches:
            description = match.group(1).strip()
            # Check if this is a valid image description
            if any(keyword in description.lower() for keyword in ALLOWED_IMAGE_KEYWORDS):
                images.append({
                    'placeholder': match.group(0),
                    'description': description,
                    'position': match.start()
                })
    
    return images

def get_image_prompt_from_groq(raw_description, section_context=""):
    """Uses Groq to convert a vague description into a high-quality SDXL prompt."""
    if not groq_client: 
        return f"Professional {raw_description}, corporate vector style, clean lines, white background"
    
    # Truncate context
    context_snippet = section_context[:1500].replace("\n", " ") if section_context else "No context provided."
    
    system = f"""You are an expert AI Art Director.
Task: Create a precise Stable Diffusion prompt based STRICTLY on the CONTEXT and DESCRIPTION.

CONTEXT (excerpt from the proposal section, derived from the RFP):
"{context_snippet}"
...

USER VISUAL REQUEST (from the model-generated placeholder, already based on this context):
"{raw_description}"

CRITICAL RULES:
- Focus ONLY on concepts, systems, actors, and flows that are clearly implied by the CONTEXT above.
- Do NOT introduce generic "cyber shields", locks, or unrelated imagery that is not mentioned or implied.
- Emphasise abstract data flows, networks, platforms, and roles that appear in the CONTEXT.
- The image must be an abstract, high-level representation of the SAME idea described in the CONTEXT and USER VISUAL REQUEST.

Style: Corporate minimalist vector art, isometric, tech blue and white palette.
Constraints: NO TEXT, NO LETTERS, NO LABELS inside the image.
Output: Return ONLY the final Stable Diffusion prompt string. Do not add explanations."""
    
    try:
        chat = groq_client.chat.completions.create(
            messages=[
                {"role": "system", "content": system}, 
                {"role": "user", "content": f"Create a prompt for: {raw_description}"}
            ],
            model=GROQ_MODEL_FOR_PROMPTS,
            temperature=0.5,
            max_tokens=200
        )
        return chat.choices[0].message.content.strip()
    except Exception as e:
        print(f"   > Groq Error: {e}")
        return f"Professional {raw_description}, corporate vector style, clean lines, white background"

def generate_image_cloudflare(prompt: str) -> str:
    """Generate image using Cloudflare API."""
    if not CLOUDFLARE_ACCOUNT_ID or not CLOUDFLARE_API_TOKEN:
        print("   > Cloudflare credentials missing.")
        return None
    
    # Create unique filename with absolute path
    unique_id = uuid.uuid4().hex[:8]
    filename = f"img_{unique_id}.png"
    filepath = os.path.join(IMAGES_DIR, filename)
    
    api_url = f"https://api.cloudflare.com/client/v4/accounts/{CLOUDFLARE_ACCOUNT_ID}/ai/run/{CLOUDFLARE_MODEL_ID}"
    headers = {
        "Authorization": f"Bearer {CLOUDFLARE_API_TOKEN}",
        "Content-Type": "application/json"
    }
    
    # Refine prompt
    final_prompt = f"{prompt}, corporate vector style, flat design, white background, high quality, 4k"
    
    payload = {
        "prompt": final_prompt,
        "num_steps": 20,
        "guidance": 7.5
    }
    
    print(f"   > Generating Image via Cloudflare: {final_prompt[:50]}...")
    
    try:
        response = requests.post(api_url, headers=headers, json=payload, timeout=30)
        
        if response.status_code == 200:
            content = response.content
            
            # Check for image data
            if content.startswith(b'\x89PNG') or content.startswith(b'\xff\xd8'):
                with open(filepath, "wb") as f:
                    f.write(content)
                print(f"   ✓ Image saved: {filepath}")
                return filepath
                
            # Try JSON response
            try:
                result = response.json()
                if "result" in result and "image" in result["result"]:
                    image_b64 = result["result"]["image"]
                    image_data = base64.b64decode(image_b64)
                    with open(filepath, "wb") as f:
                        f.write(image_data)
                    print(f"   ✓ Image saved: {filepath}")
                    return filepath
            except:
                pass
                
            print(f"   > Failed to parse valid image from Cloudflare")
            return None
            
        print(f"   > Cloudflare Error {response.status_code}: {response.text[:100]}")
        return None
        
    except Exception as e:
        print(f"   > Cloudflare Exception: {e}")
        return None

def create_fallback_image(description: str) -> str:
    """Create a simple fallback image with absolute path."""
    try:
        unique_id = uuid.uuid4().hex[:8]
        filename = f"fallback_{unique_id}.png"
        filepath = os.path.join(IMAGES_DIR, filename)
        
        # Create a simple diagram
        img = Image.new('RGB', (800, 400), color=(255, 255, 255))
        draw = ImageDraw.Draw(img)
        
        # Add border
        draw.rectangle([5, 5, 795, 395], outline=(0, 74, 173), width=3)
        
        # Add title
        try:
            font = ImageFont.truetype("arial.ttf", 20)
        except:
            font = ImageFont.load_default()
        
        # Truncate description
        display_text = description[:50] + "..." if len(description) > 50 else description
        draw.text((50, 50), f"Diagram: {display_text}", fill=(0, 0, 0), font=font)
        
        # Simple flowchart
        draw.rectangle([100, 150, 250, 250], outline=(0, 74, 173), width=2)
        draw.text((120, 180), "Start", fill=(0, 0, 0), font=font)
        
        draw.line([250, 200, 300, 200], fill=(0, 74, 173), width=2)
        
        draw.rectangle([300, 150, 450, 250], outline=(0, 74, 173), width=2)
        draw.text((320, 180), "Process", fill=(0, 0, 0), font=font)
        
        draw.line([450, 200, 500, 200], fill=(0, 74, 173), width=2)
        
        draw.rectangle([500, 150, 650, 250], outline=(0, 74, 173), width=2)
        draw.text((520, 180), "Result", fill=(0, 0, 0), font=font)
        
        # Arrow
        draw.polygon([495, 195, 495, 205, 500, 200], fill=(0, 74, 173))
        
        img.save(filepath, format="PNG")
        print(f"   ✓ Created fallback image: {filepath}")
        return filepath
        
    except Exception as e:
        print(f"   > Fallback image creation failed: {e}")
        return None

def generate_image_for_description(description: str, section_context: str = "") -> str:
    """Generate an image based on description and return file path."""
    
    print(f"   > Generating image for: {description}")
    
    # Generate enhanced prompt
    prompt = get_image_prompt_from_groq(description, section_context)
    
    # Try Cloudflare first
    img_path = generate_image_cloudflare(prompt)
    
    # If Cloudflare fails, create fallback
    if not img_path or not os.path.exists(img_path):
        print("   > Cloudflare failed, creating fallback image...")
        img_path = create_fallback_image(description)
    
    return img_path

def cleanup_images():
    """Clean up generated images directory."""
    try:
        if os.path.exists(IMAGES_DIR):
            for file in os.listdir(IMAGES_DIR):
                file_path = os.path.join(IMAGES_DIR, file)
                try:
                    if os.path.isfile(file_path):
                        os.unlink(file_path)
                except Exception as e:
                    print(f"   > Could not delete {file_path}: {e}")
    except Exception as e:
        print(f"   > Cleanup error: {e}")

# ==========================================
# 6. FIXED PDF GENERATOR (REPORTLAB)
# ==========================================

def generate_pdf_with_images(content_dict: Dict[str, str], output_path: str) -> str:
    """
    Generate PDF with images using ReportLab.
    """
    
    # Clean up old images first
    cleanup_images()
    
    # Create document
    doc = SimpleDocTemplate(
        output_path,
        pagesize=letter,
        rightMargin=72,
        leftMargin=72,
        topMargin=72,
        bottomMargin=72,
        title="Cyber Security Services Proposal"
    )
    
    # Get styles
    styles = getSampleStyleSheet()
    
    # Create custom styles (check if they exist first)
    custom_styles = {}
    
    # Define custom styles safely
    style_definitions = {
        'ProposalTitle': {
            'parent': 'Title',
            'fontSize': 24,
            'spaceAfter': 30,
            'alignment': 1,
            'textColor': colors.HexColor('#003366')
        },
        'SectionHeader': {
            'parent': 'Heading1',
            'fontSize': 16,
            'spaceAfter': 12,
            'spaceBefore': 20,
            'textColor': colors.HexColor('#2c3e50')
        },
        'SubsectionHeader': {
            'parent': 'Heading2',
            'fontSize': 14,
            'spaceAfter': 8,
            'spaceBefore': 15,
            'textColor': colors.HexColor('#34495e')
        },
        'BodyTextCustom': {
            'parent': 'Normal',
            'fontSize': 11,
            'spaceAfter': 6,
            'leading': 14
        },
        'ImageCaption': {
            'parent': 'Normal',
            'fontSize': 9,
            'italic': True,
            'alignment': 1,
            'spaceBefore': 2,
            'spaceAfter': 10,
            'textColor': colors.gray
        }
    }
    
    # Create styles safely
    for style_name, style_params in style_definitions.items():
        if style_name not in styles:
            parent = style_params.pop('parent')
            custom_styles[style_name] = ParagraphStyle(
                name=style_name,
                parent=styles[parent],
                **style_params
            )
            styles.add(custom_styles[style_name])
        else:
            custom_styles[style_name] = styles[style_name]
    
    # Build story
    story = []
    image_count = 0
    section_count = 0
    
    # Cover page
    story.append(Paragraph("CYBER SECURITY SERVICES PROPOSAL", custom_styles['ProposalTitle']))
    story.append(Spacer(1, 40))
    story.append(Paragraph("Prepared for:", custom_styles['BodyTextCustom']))
    story.append(Paragraph("<b>Unified National Networks (UNN)</b>", custom_styles['BodyTextCustom']))
    story.append(Spacer(1, 20))
    story.append(Paragraph(f"Date: {datetime.now().strftime('%B %d, %Y')}", custom_styles['BodyTextCustom']))
    story.append(PageBreak())
    
    # Table of Contents
    story.append(Paragraph("Table of Contents", custom_styles['SectionHeader']))
    story.append(Spacer(1, 20))
    
    for i, section in enumerate(content_dict.keys(), 1):
        story.append(Paragraph(f"{i}. {section}", custom_styles['BodyTextCustom']))
    story.append(PageBreak())
    
    # Process each section
    temp_images = []  # Store temp image paths for cleanup
    
    for section_title, content in content_dict.items():
        section_count += 1
        
        # Skip if content is empty or error
        if not content or "Error generating content" in content:
            print(f"   ⚠️ Skipping empty/error section: {section_title}")
            continue
        
        # Add section header
        story.append(Paragraph(section_title, custom_styles['SectionHeader']))
        story.append(Spacer(1, 10))
        
        # Detect image placeholders
        images = detect_image_placeholders(content)
        
        if images:
            print(f"   > Section '{section_title}' has {len(images)} image placeholders")
        
        # Split content by image placeholders
        parts = []
        last_pos = 0
        
        for img_info in sorted(images, key=lambda x: x['position']):
            # Add text before image
            text_before = content[last_pos:img_info['position']].strip()
            if text_before:
                parts.append(('text', text_before))
            
            # Add image placeholder
            parts.append(('image', img_info))
            last_pos = img_info['position'] + len(img_info['placeholder'])
        
        # Add remaining text
        text_after = content[last_pos:].strip()
        if text_after:
            parts.append(('text', text_after))
        
        # If no images, just add entire content as text
        if not parts:
            parts = [('text', content)]
        
        # Process parts
        for part_type, part_data in parts:
            if part_type == 'text':
                # Process text content line by line
                lines = part_data.split('\n')
                for line in lines:
                    line = line.strip()
                    if not line:
                        continue
                    
                    # Skip section title if it appears in content
                    if line.lower() == section_title.lower():
                        continue
                    
                    # Handle different text types
                    if line.startswith('###'):
                        clean_line = line[3:].strip()
                        story.append(Paragraph(clean_line, custom_styles['SubsectionHeader']))
                    elif line.startswith('##'):
                        clean_line = line[2:].strip()
                        story.append(Paragraph(clean_line, custom_styles['SectionHeader']))
                    elif line.startswith('**') and line.endswith('**'):
                        # Bold text
                        bold_text = line[2:-2].strip()
                        story.append(Paragraph(f"<b>{bold_text}</b>", custom_styles['BodyTextCustom']))
                    elif line.startswith('* ') or line.startswith('- '):
                        # Bullet point
                        bullet_text = line[2:].strip()
                        story.append(Paragraph(f"• {bullet_text}", custom_styles['BodyTextCustom']))
                    elif line.startswith('1. ') or line.startswith('2. ') or line.startswith('3. '):
                        # Numbered list
                        story.append(Paragraph(line, custom_styles['BodyTextCustom']))
                    elif '|' in line:
                        # Simple table (basic support)
                        cells = [cell.strip() for cell in line.strip('|').split('|')]
                        if cells:
                            row_text = " | ".join(cells)
                            story.append(Paragraph(row_text, custom_styles['BodyTextCustom']))
                    else:
                        # Regular text - clean markdown
                        clean_line = line
                        clean_line = re.sub(r'\*\*(.*?)\*\*', r'<b>\1</b>', clean_line)
                        clean_line = re.sub(r'__(.*?)__', r'<i>\1</i>', clean_line)
                        story.append(Paragraph(clean_line, custom_styles['BodyTextCustom']))
                
                story.append(Spacer(1, 5))
                
            elif part_type == 'image':
                # Generate and insert image
                if image_count >= MAX_IMAGES_PER_DOC:
                    story.append(Paragraph(f"[Image: {part_data['description']} - omitted due to limit]", custom_styles['ImageCaption']))
                    continue
                
                img_info = part_data
                description = img_info['description']
                
                # Generate image
                img_path = generate_image_for_description(description, content)
                
                if img_path and os.path.exists(img_path):
                    try:
                        # Add image to PDF
                        img = ReportLabImage(img_path, width=400, height=250)
                        img.hAlign = 'CENTER'
                        story.append(img)
                        temp_images.append(img_path)  # Track for cleanup
                        
                        # Add caption
                        caption = f"Figure {image_count + 1}: {description}"
                        story.append(Paragraph(caption, custom_styles['ImageCaption']))
                        
                        image_count += 1
                            
                    except Exception as e:
                        print(f"   > Error adding image to PDF: {e}")
                        story.append(Paragraph(f"[Image: {description} - generation failed]", custom_styles['ImageCaption']))
                else:
                    story.append(Paragraph(f"[Image: {description} - not generated]", custom_styles['ImageCaption']))
                
                story.append(Spacer(1, 10))
        
        # Add page break between sections (except last one)
        if section_count < len([c for c in content_dict.values() if c]):
            story.append(PageBreak())
    
    # Build PDF
    try:
        doc.build(story)
        print(f"✅ PDF generated successfully with {image_count} images: {output_path}")
        
        # Clean up temp images
        for img_path in temp_images:
            try:
                if os.path.exists(img_path):
                    os.remove(img_path)
            except:
                pass
        
        return output_path
    except Exception as e:
        print(f"❌ Error building PDF with ReportLab: {e}")
        
        # Clean up temp images
        for img_path in temp_images:
            try:
                if os.path.exists(img_path):
                    os.remove(img_path)
            except:
                pass
        
        # Fallback to simple PDF
        return generate_simple_pdf(content_dict, output_path)

def generate_simple_pdf(content_dict: Dict[str, str], output_path: str) -> str:
    """Generate a simple PDF without images as fallback."""
    try:
        # Use FPDF with UTF-8 support
        pdf = FPDF()
        pdf.add_font('DejaVu', '', 'DejaVuSans.ttf', uni=True)
        pdf.add_font('DejaVu', 'B', 'DejaVuSans-Bold.ttf', uni=True)
        pdf.set_auto_page_break(auto=True, margin=15)
        pdf.add_page()
        
        # Cover
        pdf.set_font('DejaVu', 'B', 20)
        pdf.cell(0, 40, 'Cyber Security Services Proposal', 0, 1, 'C')
        pdf.set_font('DejaVu', '', 12)
        pdf.cell(0, 10, 'Prepared for Unified National Networks (UNN)', 0, 1, 'C')
        pdf.cell(0, 10, f'Date: {datetime.now().strftime("%B %d, %Y")}', 0, 1, 'C')
        pdf.add_page()
        
        # Content
        for section_title, content in content_dict.items():
            if not content or "Error generating content" in content:
                continue
                
            pdf.set_font('DejaVu', 'B', 14)
            pdf.cell(0, 10, section_title, 0, 1)
            pdf.ln(5)
            
            pdf.set_font('DejaVu', '', 11)
            
            # Clean content - sanitize text
            clean_content = sanitize_text(content)
            clean_content = re.sub(r'\[IMAGE[^\]]*\]', '[Diagram]', clean_content)
            clean_content = re.sub(r'\*\*|##|###', '', clean_content)
            
            # Split into lines
            lines = clean_content.split('\n')
            for line in lines:
                line = line.strip()
                if line:
                    # Handle long lines
                    if len(line) > 100:
                        # Split long lines
                        words = line.split()
                        current_line = ""
                        for word in words:
                            if len(current_line) + len(word) + 1 < 100:
                                current_line += word + " "
                            else:
                                if current_line:
                                    pdf.multi_cell(0, 6, current_line)
                                    pdf.ln(2)
                                current_line = word + " "
                        if current_line:
                            pdf.multi_cell(0, 6, current_line)
                            pdf.ln(2)
                    else:
                        pdf.multi_cell(0, 6, line)
                        pdf.ln(2)
            
            pdf.ln(10)
        
        pdf.output(output_path)
        print(f"⚠️  Simple PDF generated (no images): {output_path}")
        return output_path
        
    except Exception as e:
        print(f"❌ Even simple PDF generation failed: {e}")
        # Create minimal error PDF with ASCII only
        pdf = FPDF()
        pdf.add_page()
        pdf.set_font('Arial', 'B', 16)
        pdf.cell(0, 10, 'Proposal Generated', 0, 1)
        pdf.set_font('Arial', '', 12)
        pdf.multi_cell(0, 10, "A proposal was generated but couldn't be saved with images.")
        pdf.multi_cell(0, 10, f"Sections: {len(content_dict)}")
        
        error_path = f"proposal_{datetime.now().strftime('%Y%m%d_%H%M%S')}.pdf"
        pdf.output(error_path)
        return error_path

# ==========================================
# 7. MAIN GENERATION FUNCTION
# ==========================================

def generate_complete_proposal(rfp_analysis: List[Dict]) -> Dict:
    """
    Generate a complete proposal with images.
    """
    
    print("\n" + "="*60)
    print("GENERATING COMPLETE PROPOSAL")
    print("="*60)
    
    # Generate content for each section
    content_dict = {}
    
    for section_title in PROPOSAL_SECTION_TITLES:
        print(f"\n📝 Generating: {section_title}")
        
        # Generate section content
        content = generate_section_content(section_title, rfp_analysis)
        content_dict[section_title] = content
    
    print(f"\n📊 Summary: Generated {len(content_dict)} sections")
    
    # Generate output file
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    output_path = f"proposal_{timestamp}.pdf"
    
    try:
        # Generate PDF with images
        pdf_path = generate_pdf_with_images(content_dict, output_path)
        
        return {
            'status': 'success',
            'content': content_dict,
            'pdf_path': pdf_path,
            'images_generated': sum(len(detect_image_placeholders(c)) for c in content_dict.values()),
            'sections': len(content_dict)
        }
        
    except Exception as e:
        print(f"❌ Proposal generation failed: {e}")
        
        # Try fallback
        try:
            fallback_path = generate_simple_pdf(content_dict, output_path)
            return {
                'status': 'partial_success',
                'content': content_dict,
                'pdf_path': fallback_path,
                'images_generated': 0,
                'sections': len(content_dict),
                'error': str(e)
            }
        except Exception as e2:
            return {
                'status': 'error',
                'error': f"Both main and fallback failed: {str(e)} | {str(e2)}"
            }

# ==========================================
# 8. COMPATIBILITY FUNCTIONS
# ==========================================

def generate_pdf_document(content_dict, output_path):
    """Wrapper for compatibility with existing code."""
    return generate_pdf_with_images(content_dict, output_path)

def generate_word_report(analysis_data: list, filename: str):
    """Generate Word report (stub for compatibility)."""
    try:
        from docx import Document
        from io import BytesIO
        
        doc = Document()
        doc.add_heading(f"Analysis: {filename}", 0)
        
        for item in analysis_data:
            if hasattr(item, 'section'):
                section = item.section
                details = item.details
            else:
                section = item.get('section', '')
                details = item.get('details', '')
            
            doc.add_heading(section, level=1)
            doc.add_paragraph(details[:5000])
        
        output = BytesIO()
        doc.save(output)
        output.seek(0)
        return output
    except:
        return None

def generate_ppt_report(analysis_data: list, filename: str):
    """Generate PowerPoint report (stub for compatibility)."""
    try:
        from pptx import Presentation
        from io import BytesIO
        
        prs = Presentation()
        
        # Title slide
        title_slide = prs.slides.add_slide(prs.slide_layouts[0])
        title_slide.shapes.title.text = f"Analysis: {filename}"
        
        # Content slides
        for item in analysis_data:
            if hasattr(item, 'section'):
                section = item.section
                details = item.details
            else:
                section = item.get('section', '')
                details = item.get('details', '')
            
            slide = prs.slides.add_slide(prs.slide_layouts[1])
            slide.shapes.title.text = section
            slide.shapes.placeholders[1].text = details[:1000]
        
        output = BytesIO()
        prs.save(output)
        output.seek(0)
        return output
    except:
        return None

def generate_pdf_report(analysis_data: list, filename: str):
    """Generate simple PDF report (stub for compatibility)."""
    try:
        from io import BytesIO
        
        pdf = FPDF()
        pdf.add_page()
        pdf.set_font("Arial", 'B', 16)
        pdf.cell(0, 10, f"Analysis: {filename}", 0, 1)
        pdf.set_font("Arial", '', 11)
        
        for item in analysis_data:
            if hasattr(item, 'section'):
                section = item.section
                details = item.details
            else:
                section = item.get('section', '')
                details = item.get('details', '')
            
            pdf.set_font("Arial", 'B', 12)
            pdf.cell(0, 10, sanitize_text(section), 0, 1)
            pdf.set_font("Arial", '', 10)
            
            # Clean and truncate details
            clean_details = sanitize_text(details)
            clean_details = re.sub(r'\[IMAGE[^\]]*\]', '', clean_details)
            clean_details = clean_details[:2000]
            
            pdf.multi_cell(0, 6, clean_details)
            pdf.ln(3)
        
        output = BytesIO()
        pdf.output(output)
        output.seek(0)
        return output
    except:
        return None