def page_count(items: int, page_size: int) -> int:
    """Count all pages, including any partial page. Requires items >= 0 and page_size > 0."""
    return (items + page_size - 1) // page_size
